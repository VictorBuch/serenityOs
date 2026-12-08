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

  flake.modules.homeManager.llama-cpp.programs.pi-coding-agent = {
    settings = {
      defaultProvider = "llama-cpp-local";
      defaultModel = "qwen";
      modelThinkingLevels."llama-cpp-local/qwen" = "low";
    };
    models.providers.llama-cpp-local = {
      name = "llama.cpp (local)";
      baseUrl = "http://127.0.0.1:${port}/v1";
      api = "openai-completions";
      apiKey = "none";
      models = [
        {
          id = "qwen";
          name = "Qwen4 35B-A3B";
          reasoning = true;
          thinkingLevelMap = {
            minimal = null;
            low = "low";
            medium = null;
            high = "high";
            xhigh = "xhigh";
          };
          contextWindow = context;
          maxTokens = 8192;
          cost = {
            input = 0;
            output = 0;
            cacheRead = 0;
            cacheWrite = 0;
          };
        }
      ];
    };
  };
}
