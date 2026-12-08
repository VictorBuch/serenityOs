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
    programs.opencode.settings.agents.qwen = {
      mode = "primary";
      model = "llama-cpp/local";
      description = "Local Qwen4 via llama.cpp with a small prompt and core tools only";
      system = "You are a concise coding assistant working in the user's repository. Use the tools to read and edit files and run commands. Keep answers short.";
      permissions =
        map
          (action: {
            inherit action;
            resource = "*";
            effect = "deny";
          })
          [
            "execute"
            "subagent"
            "question"
            "generate_image"
            "generate_video"
            "websearch"
            "webfetch"
            "skill"
            "automation_*"
            "opencode_*"
            "gitea_*"
            "nixos_*"
            "dart_*"
          ];
    };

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
