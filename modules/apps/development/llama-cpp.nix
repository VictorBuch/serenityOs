let
  port = "8012";
  context = 131072;
in
{
  flake.modules.nixos.llama-cpp =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.llama-cpp-vulkan ];
    };

  flake.modules.homeManager.llama-cpp =
    { pkgs, ... }:
    {
      systemd.user.services.llama-swap = {
        Unit.Description = "llama-swap: serve Qwen on demand";
        Install.WantedBy = [ "default.target" ];
        Service = {
          ExecStart = "${pkgs.llama-swap}/bin/llama-swap --listen 127.0.0.1:${port} --config ${
            (pkgs.formats.yaml { }).generate "llama-swap.yaml" {
              healthCheckTimeout = 900;
              models.qwen = {
                ttl = 300;
                cmd = "${pkgs.llama-cpp-vulkan}/bin/llama-server --port \${PORT} -hf unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M -ngl 99 --n-cpu-moe 20 -t 8 -b 2048 -ub 2048 -c ${toString context} -np 1 -ctk q8_0 -ctv q8_0 --flash-attn on --jinja --offline";
              };
            }
          }";
          Restart = "on-failure";
        };
      };

      programs.pi-coding-agent = {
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
    };
}
