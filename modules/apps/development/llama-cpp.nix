let
  port = "8012";
  context = 131072;
  maxTokens = 32768;
  thinkBudget = 8192;
in
{
  flake.modules.nixos.llama-cpp =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.llama-cpp-vulkan ];
    };

  flake.modules.homeManager.llama-cpp =
    { config, pkgs, ... }:
    let
      models = "${config.home.homeDirectory}/models/qwen4-pi";
    in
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
                cmd = "${pkgs.llama-cpp-vulkan}/bin/llama-server --port \${PORT} -m ${models}/Qwen4-35B-A3B-v4.2-Uncensored-Mixed-Q4_K_M.gguf --ple ${models}/Qwen4-35B-A3B-PLE-Q4.gguf --mmproj ${models}/mmproj-BF16.gguf -ngl 99 --n-cpu-moe 20 -t 8 -b 2048 -ub 2048 -c ${toString context} -np 1 -ctk q8_0 -ctv q8_0 --flash-attn on --jinja --offline --reasoning-budget ${toString thinkBudget} --reasoning-budget-message 'Time to answer.' --temp 0.6 --top-k 20 --min-p 0 --presence-penalty 0.0";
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
          compaction.modelOverrides."llama-cpp-local/qwen".reserveTokens = maxTokens + 8192;
        };
        models.providers.llama-cpp-local = {
          name = "llama.cpp (local)";
          baseUrl = "http://127.0.0.1:${port}/v1";
          api = "openai-completions";
          apiKey = "none";
          models = [
            {
              id = "qwen";
              name = "Qwen4 35B-A3B Pi v4.2 Uncensored";
              reasoning = true;
              input = [
                "text"
                "image"
              ];
              thinkingLevelMap = {
                minimal = null;
                low = "low";
                medium = null;
                high = "high";
                xhigh = "xhigh";
              };
              contextWindow = context;
              inherit maxTokens;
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
