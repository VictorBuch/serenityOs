{
  lib,
  stdenv,
  rustPlatform,
  fetchFromGitHub,
  pkg-config,
  autoPatchelfHook,
  fontconfig,
  wayland,
  libxkbcommon,
  libGL,
  vulkan-loader,
  dbus,
  libva,
  libx11,
  libxcb,
  libxcursor,
  libxi,
  libxrender,
}:
rustPlatform.buildRustPackage {
  pname = "figcraft";
  version = "0.19.0-joined";

  src = fetchFromGitHub {
    owner = "VictorBuch";
    repo = "figcraft";
    rev = "bc4cbf642c10b342c2eae2b4da10d4272bfaf7a0";
    hash = "sha256-GxMBUZYzQ2crCWA09tNf/TOSivO5kfb1XWdEnlN0IJQ=";
  };

  cargoHash = "sha256-yFTb7j6Lux8jXE2ZEDvYqT3TmeIIUdoix9h+4l9Wbew=";

  postPatch = ''
    sed -i -E '/^(egui_demo_lib|egui_inspection|egui_kittest|egui_system_font_provider) = /d' Cargo.toml
  '';

  cargoBuildFlags = [
    "-p"
    "figcraft"
    "-p"
    "figcraft-cli"
  ];
  doCheck = false;

  nativeBuildInputs = [
    pkg-config
    autoPatchelfHook
  ];
  buildInputs = [
    stdenv.cc.cc.lib
    fontconfig
  ];
  runtimeDependencies = [
    wayland
    libxkbcommon
    libGL
    vulkan-loader
    (lib.getLib dbus)
    fontconfig
    (lib.getLib libva)
    libx11
    libxcb
    libxcursor
    libxi
    libxrender
  ];

  postInstall = ''
    install -Dm644 packaging/linux/ai.storyteller.figcraft.desktop -t $out/share/applications
    install -Dm644 packaging/linux/ai.storyteller.figcraft.mime.xml $out/share/mime/packages/ai.storyteller.figcraft.xml
    mkdir -p $out/share/icons
    cp -R assets/app-icon/hicolor $out/share/icons/
  '';

  meta = {
    homepage = "https://github.com/VictorBuch/figcraft";
    license = lib.licenses.asl20;
    platforms = [ "x86_64-linux" ];
    mainProgram = "figcraft";
  };
}
