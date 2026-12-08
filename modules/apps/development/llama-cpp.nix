let
  port = "8012";
  context = 65536;
in
{
  flake.modules.nixos.llama-cpp =
    { pkgs, ... }:
    {
      environment.systemPackages = [
        pkgs.llama-cpp-vulkan
        (pkgs.writeShellScriptBin "qwen" ''
          exec ${pkgs.llama-cpp-vulkan}/bin/llama-server --port ${port} \
            -hf unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M \
            -ngl 99 --n-cpu-moe 20 -c ${toString context} -np 1 --flash-attn on --jinja "$@"
        '')
      ];
    };

  flake.modules.homeManager.llama-cpp = {
    programs.opencode.settings.provider.llama-cpp = {
      npm = "@ai-sdk/openai-compatible";
      name = "llama.cpp (local)";
      options.baseURL = "http://127.0.0.1:${port}/v1";
      models.local = {
        name = "llama-server";
        limit = {
          inherit context;
          output = 8192;
        };
      };
    };
  };
}
