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
  version = "0.20.0-joined";

  src = fetchFromGitHub {
    owner = "VictorBuch";
    repo = "figcraft";
    rev = "b1be1a09bea7e5cf47cdbf41630e9c83552ec4ce";
    hash = "sha256-DepZad6c08W7OpPkAfoGTgYrhQartrzj1Ft4KMq2Gbk=";
  };

  cargoHash = "sha256-zDigj1Pe3GQnI+7u1H+XWMEA8bAw45cABv4jpVUJe+I=";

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
