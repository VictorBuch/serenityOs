{
  inputs,
  ...
}:
final: prev:
let
  expiring = import ./expiring.nix { inherit (prev) lib; };
in
{
  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
    (pyFinal: pyPrev: {
      ocrmypdf =
        expiring.onBump pyPrev.ocrmypdf "17.13.0"
          "re-check test_builtins_registered_without_package_discovery"
          (
            pyPrev.ocrmypdf.overrideAttrs (old: {
              disabledTests = (old.disabledTests or [ ]) ++ [
                "test_builtins_registered_without_package_discovery"
              ];
            })
          );

      # Their tests need pytest-asyncio 0.26, which breaks on pytest 9.2.
      hyperion-py =
        expiring.onBump pyPrev.hyperion-py "0.7.6" "retest the build with its tests on"
          (pyPrev.hyperion-py.overridePythonAttrs { doCheck = false; });
      aiopyarr =
        expiring.onBump pyPrev.aiopyarr "23.4.0" "retest the build with its tests on"
          (pyPrev.aiopyarr.overridePythonAttrs { doCheck = false; });

      # Pins pycryptodome 3, nixpkgs ships 4. Fixed in nixpkgs by a9ac6891c.
      python-roborock =
        expiring.when (pyPrev.python-roborock ? pythonRelaxDeps || pyPrev.python-roborock.version != "7.26.1")
          "nixpkgs has the python-roborock fix: drop this override"
          (pyPrev.python-roborock.overridePythonAttrs { pythonRelaxDeps = [ "pycryptodome" ]; });
    })
  ];

  # AI coding agents from numtide/llm-agents.nix
  llm-agents = inputs.llm-agents.packages.${final.stdenv.hostPlatform.system};

  # Herdr: mouse-first terminal multiplexer (flake ships only a package)
  herdr = inputs.herdr.packages.${final.stdenv.hostPlatform.system}.default;

  # Lute v3 - language learning web application
  lute-v3 = final.callPackage ../packages/lute-v3 { };

  # fee[dB]ack - guitar practice app, wrapped from the upstream AppImage
  feedback-desktop = final.callPackage ../packages/feedback-desktop { };

  # ES-DE, removed from nixpkgs (freeimage); wrapped from the upstream AppImage
  es-de = final.callPackage ../packages/es-de { };

  # storytold Craft apps (PhotoCraft, FilmCraft, ...) from release tarballs; bump with
  # packages/craft-apps/update.sh
  craft-apps = final.callPackage ../packages/craft-apps { } // {
    figcraft = final.callPackage ../packages/craft-apps/figcraft-fork.nix { };
  };
  figcraft-server = final.callPackage ../packages/craft-apps/figcraft-server.nix { };

  # Rocksmith .psarc -> fee[dB]ack .feedpak converter, installed alongside the app
  psarc2feedpak = final.callPackage ../packages/psarc2feedpak { };

  # rtirq: raises the priority of the audio interface's IRQ threads. Used by
  # modules/nixos/system/audio-performance.nix via musnix.rtirq.
  #
  # musnix ships this package through its own `nixpkgs.overlays` declaration, which this
  # flake never applies -- modules/flake/hosts.nix passes `pkgs` to the system builder, so
  # module-level overlays are ignored (nix says so at every eval). It is not in nixpkgs
  # under any name, so without this line musnix.rtirq.enable fails with
  # "attribute 'rtirq' missing". Only the package is pulled across; the rest of musnix's
  # overlay is its PREEMPT_RT kernel set, which audio-performance.nix deliberately avoids.
  rtirq =
    expiring.whenPackaged prev "rtirq"
      "drop this attr and let musnix.rtirq.enable use the nixpkgs package"
      (final.callPackage "${inputs.musnix}/pkgs/os-specific/linux/rtirq" { });

  # nixpkgs ships build 12774; Qwen4 (pre-tokenizer 'qwen4') needs b12969+.
  llama-cpp-vulkan =
    expiring.onBump prev.llama-cpp-vulkan "1.1.0"
      "nixpkgs bumped llama.cpp -- drop this pin if it loads Qwen4"
      (
        prev.llama-cpp-vulkan.overrideAttrs {
          version = "b13070";
          src = final.fetchFromGitHub {
            owner = "ggml-org";
            repo = "llama.cpp";
            tag = "b13070";
            hash = "sha256-7bCyLsCzhf4wyp78W5wAL+xmiuV7mNj5Z35MSMs68CE=";
          };
          npmDepsHash = "sha256-ogXf1Ay3TnCLbkMcXVHdZhxL3PzJdlMT+RyXpcy/Qrw=";
        }
      );

  # === Audio wine tracks (see modules/apps/audio/reaper.nix, apps.audio.reaper.wineTrack) ===
  #
  # "pinned" track. Wine 9.20 stagingFull from the nixpkgs-wine920 input. This is the
  # default because yabridge 5.1.1 (the last release) requires wine <= 9.21, and 9.22+
  # breaks plugin GUIs outright: https://github.com/robbert-vdh/yabridge/issues/382
  # stagingFull pulls in the full set of optional deps for maximum installer compatibility.
  #
  # NOTE: the plugin *hosts* run under whatever wine yabridge was built against, not this
  # one -- nixpkgs' yabridge hardcodes its wine via hardcode-dependencies.patch plus a
  # postFixup that rewrites the winegcc wrapper. This attr is what installers, winetricks
  # and the audio-wine helper use, and it must stay version-matched to the yabridge build
  # so both halves agree on the prefix layout.
  wineAudioPinned =
    let
      wine920Pkgs = import inputs.nixpkgs-wine920 {
        system = final.stdenv.hostPlatform.system;
        config = {
          allowUnfree = true;
        };
      };
    in
    expiring.onBump prev.yabridge "5.1.1"
      "yabridge moved past the release that caps wine at 9.21 -- recheck whether the pinned track is still needed"
      wine920Pkgs.wineWowPackages.stagingFull;

  # "modern" track. Current unstable wine staging (11.x). Only usable together with the
  # yabridge new-wine10-embedding branch (packages/yabridge-wine10), which is the only
  # version that can embed plugin editors under wine 10/11:
  # https://github.com/robbert-vdh/yabridge/issues/409
  # wineWow64Packages, not the deprecated wineWowPackages alias.
  wineAudioModern = final.wineWow64Packages.stagingFull;

  # The other half of the "modern" track. Built on the unstable toolchain (not
  # pkgs-stable) -- the wineg++/meson cross-build is sensitive to the wine it is pointed
  # at, and mixing channels is what broke earlier attempts to swap yabridge's wine.
  yabridge-wine10 = final.callPackage ../packages/yabridge-wine10 { };
  yabridgectl-wine10 = final.yabridge-wine10.yabridgectl;

  # gcc 16 defaults to C++20. SWS only declares a minimum standard (cxx_std_11), so
  # it compiles as C++20 and breaks on ContextAction no longer being an aggregate
  # (deleted copy ctor). Pin it back to C++17.
  reaper-sws-extension =
    expiring.onBump prev.reaper-sws-extension "2.14.0.7"
      "retest the build without the C++17 pin, then delete this override"
      (
        prev.reaper-sws-extension.overrideAttrs (old: {
          cmakeFlags = (old.cmakeFlags or [ ]) ++ [ "-DCMAKE_CXX_STANDARD=17" ];
        })
      );

  # mod_zip 1.3.0 sets `pieces_sent` but never reads it. nginx compiles its addons
  # with -Werror, and gcc 16 now flags that as -Wunused-but-set-variable, so the
  # whole nginx build fails. Pulled in on mal by services.romm.
  nginxModules = prev.nginxModules // {
    zip =
      expiring.onBump prev.nginxModules.zip "1.3.0"
        "retest the nginx build without the unused-variable patch, then delete this override"
        (
          prev.nginxModules.zip.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace ngx_http_zip_module.c \
                --replace-fail "pieces_sent = 0;" "pieces_sent = 0; (void) pieces_sent;"
            '';
          })
        );
  };

  # recode is broken on darwin: every invocation prints
  #   Charset WINDOWS-874 already exists and is not CP874
  # and then segfaults. Its own test suite catches this (10 failures, then
  # "check-local: Segmentation fault: 11"), which is what makes the build fail
  # rather than silently ship a dead binary. It takes fortune-mod down with it
  # (librecode is a buildInput), and with it the tmux status-right fortune.
  #
  # Cause: recode has no charset list of its own for its iconv module. tables.py
  # shells out to `iconv -l` at build time and reads one charset plus its aliases
  # per line. That parse assumes GNU libiconv's output, but on darwin nixpkgs'
  # `libiconv` is Apple's fork (115.100.1), whose `iconv -l` groups by conversion
  # module rather than by charset: WINDOWS-874 appears in both the CP1162 and the
  # CP874 lines, and one line runs ISO-8859-1 straight through ISO-8859-16. Every
  # repeated name hits recode_declare_alias's contradiction check in src/names.c,
  # which calls recode_error and returns NULL, and module_iconv's caller does not
  # survive the aborted table build.
  #
  # Fix: put GNU libiconv's `iconv` first on the build PATH so tables.py reads the
  # format it was written for. Table generation only -- the library still links
  # Apple's libiconv, which accepts these names at runtime. Linux already has a
  # GNU-compatible `iconv -l`, so leave it alone and avoid a mass rebuild there.
  recode =
    if prev.stdenv.hostPlatform.isDarwin then
      prev.recode.overrideAttrs (old: {
        nativeBuildInputs = [ final.libiconvReal ] ++ (old.nativeBuildInputs or [ ]);
      })
    else
      prev.recode;

  # DaVinci Resolve Studio: byte-level patches to the shipped binaries.
  #
  # bin/resolve lives in the inner `stdenv.mkDerivation` that package.nix binds
  # in a `let`; the buildFHSEnv wrapper only references its store path. That
  # inner derivation isn't exposed via .override, but `stdenv` is — so wrap
  # mkDerivation to append the patches to postFixup.
  #
  # These patterns are matched against one specific build, so every one carries
  # an exact-hit-count guard: a Resolve version bump fails the build loudly
  # instead of silently shipping an unpatched binary.
  davinci-resolve-studio =
    let
      inherit (final.lib)
        all
        assertMsg
        concatMapStrings
        concatStrings
        groupBy
        mapAttrsToList
        ;

      # Built from the same rolling nixpkgs as everything else. The byte
      # patches below still carry exact-hit-count guards, so a Resolve bump
      # fails the build loudly instead of silently shipping an unpatched
      # binary.
      resolvePkgs = prev;

      # Each entry is one byte substitution. To add another, append an attrset:
      #
      #   {
      #     name = "short-kebab-case-label";   # spliced into the failure message
      #     find = ''\x48\x8B\x45\xC8'';       # perl regex source, see below
      #     replace = ''\x48\x8B\x45\xC0'';    # MUST be the same byte length
      #     file = "bin/resolve";              # optional, this is the default
      #     count = 1;                         # optional, expected hit count
      #   }
      #
      # `find` and `replace` are spliced verbatim into a perl s///, so they are
      # regex/replacement *source*, not literals: write raw bytes as \xNN, and
      # `.` `(` `)` `$1` behave as regex metacharacters. Constraints:
      #   - no literal `/` (it is the delimiter) — use \x2F
      #   - no literal `'` anywhere (the program is a single-quoted shell arg)
      #   - find and replace must expand to the same byte length; the generated
      #     script asserts this, because an s/// of unequal length shifts every
      #     later byte and silently destroys the ELF
      # All patches for one file run as a single -0777 (slurp) pass in list
      # order, so \x0A is fine in a pattern and `.` never has to cross a line
      # boundary — but a later patch sees the output of the earlier ones.
      patches = [
        # Two sites, 0x37 bytes apart, both:
        #   call <init>; mov %eax,-0x4(%rbp); cmpl $0x0,-0x4(%rbp); je +0x11
        # where the not-taken path does ctx->err = ret; return 0. 74 -> EB
        # (je -> jmp) skips both bail-outs and continues as if the calls had
        # succeeded. .text vaddr 0x97e0741 and 0x97e0778.
        #
        # This subsumes the narrower \x03\x00\x89\x45... form of the same patch,
        # which anchored on the preceding call's rel32 tail to hit only the
        # first site. count = 2 is the stronger guard: it fails the build if
        # either site drifts, where two separate count = 1 entries would not.
        {
          name = "skip-error-bailouts";
          find = ''\x74\x11\x48\x8B\x45\xC8\x8B\x55\xFC\x89\x50\x58\xB8\x00\x00\x00'';
          replace = ''\xEB\x11\x48\x8B\x45\xC8\x8B\x55\xFC\x89\x50\x58\xB8\x00\x00\x00'';
          count = 2;
        }

        # .text vaddr 0xddcd08:
        #   test %bpl,%bpl; je +0x19; mov $0x16,%edi; mov $0x13f,%esi;
        #   call <report>; mov $0xffffffff,%eax; jmp <epilogue>
        # 74 -> 75 (je -> jne) inverts the guard, so the report(0x16=EINVAL,
        # 0x13f) / return -1 path is taken when the flag is clear rather than
        # set. The two `.` wildcards are the jump displacement and the low byte
        # of $0x13f; $1 carries the matched bytes through unchanged.
        {
          name = "invert-einval-guard";
          find = ''\x74(.\xBF\x16\x00\x00\x00\xBE.\x01\x00\x00\xE8..\xFF)'';
          replace = ''\x75$1'';
        }
      ];

      expect = p: toString (p.count or 1);

      mkSub = p: ''
        $n = s/${p.find}/${p.replace}/g || 0;
        die "  patch ${p.name}: matched $n site(s), want ${expect p}\n" unless $n == ${expect p};
      '';

      # One slurp pass per file: read once, apply every substitution in order,
      # verify the length is untouched, then let -i rename the result into
      # place (which also avoids needing write permission on the 0555 binary).
      patchFile = file: ps: ''
        echo "patching $out/${file} (${toString (builtins.length ps)} patches)"
        perl -0777 -pi -e 'my $len = length($_); my $n;
        ${concatMapStrings mkSub ps}
          my $end = length($_);
          die "  byte length changed: $len -> $end (find/replace differ in length)\n" unless $end == $len;' \
          "$out/${file}"
      '';
    in
    assert assertMsg (all (p: builtins.match "[a-z0-9-]+" p.name != null)
      patches
    ) "davinci-resolve-studio: patch names must be kebab-case (they are spliced into a perl string)";
    let
      patched = resolvePkgs.davinci-resolve-studio.override {
        stdenv = resolvePkgs.stdenv // {
          mkDerivation =
            attrs:
            (resolvePkgs.stdenv.mkDerivation attrs).overrideAttrs (old: {
              nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ resolvePkgs.perl ];
              postFixup =
                (old.postFixup or "")
                + concatStrings (mapAttrsToList patchFile (groupBy (p: p.file or "bin/resolve") patches));
            });
        };
      };
    in
    # The FHS sandbox would by default load the host's GL driver and OpenCL
    # ICD from /run/opengl-driver; pinning mesa and the ROCm ICD here keeps
    # them on the exact same build as the Resolve binaries. The session's Qt
    # env is for Qt 6 on Wayland; Resolve's bundled Qt 5 has no wayland
    # plugin and crashes on host Qt plugins.
    final.symlinkJoin {
      name = "davinci-resolve-studio-${patched.version}";
      inherit (patched) version meta;
      paths = [ patched ];
      nativeBuildInputs = [ final.makeWrapper ];
      postBuild = ''
        wrapProgram $out/bin/davinci-resolve-studio \
          --set QT_QPA_PLATFORM xcb \
          --unset QT_PLUGIN_PATH \
          --unset QT_QPA_PLATFORMTHEME \
          --set LD_LIBRARY_PATH ${resolvePkgs.mesa}/lib \
          --set LIBGL_DRIVERS_PATH ${resolvePkgs.mesa}/lib/dri \
          --set __EGL_VENDOR_LIBRARY_DIRS ${resolvePkgs.mesa}/share/glvnd/egl_vendor.d \
          --set OCL_ICD_VENDORS ${resolvePkgs.rocmPackages.clr.icd}/etc/OpenCL/vendors
      '';
    };
}
