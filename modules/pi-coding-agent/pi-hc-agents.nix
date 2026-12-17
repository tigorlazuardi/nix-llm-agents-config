{
  config,
  lib,
  ...
}:
let
  cfg = config.programs.pi-coding-agent;
  supportedTools = [
    "read"
    "bash"
    "edit"
    "write"
    "grep"
    "find"
    "ls"
  ];

  pluginEnabled = cfg.enable && cfg.plugins.pi-hc-agents.enable;
  # Opt-in via an explicit native tool allowlist: hc agents need one anyway, and
  # partial overrides (for example a lone model override for an agent that no
  # longer exists) stay inert.
  managedAgents = lib.filterAttrs (_: agent: agent.tools.allow != null) cfg.agents;
  agentNames = builtins.attrNames managedAgents;

  resolveTools =
    agent:
    if agent.tools.allow == null then [ ] else lib.intersectLists supportedTools agent.tools.allow;
  resolveModel =
    model: if lib.hasInfix "/" model then model else "${cfg.settings.defaultProvider}/${model}";
  referencedSkills = lib.concatMap (
    name: if managedAgents.${name}.skills == null then [ ] else managedAgents.${name}.skills
  ) agentNames;
  unknownSkills = builtins.filter (name: !(builtins.hasAttr name cfg.skills)) referencedSkills;
  invalidToolLists = builtins.filter (
    name: managedAgents.${name}.tools.allow == null || resolveTools managedAgents.${name} == [ ]
  ) agentNames;

  flattenDescription =
    description: lib.trim (lib.replaceStrings [ "\r\n" "\n" "\r" ] [ " " " " " " ] description);

  # pi-hc-agents (@johnnywu/pi-herdr-agents) parses definitions with a strict
  # single-line `key: value` reader: `model` and legacy pi-herdr-agents keys
  # throw, and values stay unquoted plain scalars. Rendered agents are leaves
  # (`maxDepth: 0`) with the default prompt replaced, matching the old renderer.
  renderAgent =
    name:
    let
      agent = managedAgents.${name};
      prompt = if builtins.isPath agent.prompt then builtins.readFile agent.prompt else agent.prompt;
      lines = [
        "---"
        "name: ${name}"
        "description: ${flattenDescription agent.description}"
      ]
      ++ lib.optional (agent.model != null) "models: ${resolveModel agent.model}"
      ++ lib.optional (agent.effort != null) "thinking: ${agent.effort}"
      ++ [
        "tools: ${lib.concatStringsSep ", " (resolveTools agent)}"
        "systemPrompt: replace"
        "maxDepth: 0"
      ]
      ++ lib.optional (agent.skills != null) "skills: ${lib.concatStringsSep ", " agent.skills}"
      ++ [ "---" ];
    in
    lib.concatStringsSep "\n" lines + "\n" + prompt;
in
{
  config = lib.mkIf pluginEnabled {
    assertions = [
      {
        assertion = unknownSkills == [ ];
        message = "Pi agents reference undefined skills: ${lib.concatStringsSep ", " unknownSkills}";
      }
      {
        assertion = invalidToolLists == [ ];
        message = "pi-hc-agents agents require at least one native Pi tool: ${lib.concatStringsSep ", " invalidToolLists}";
      }
    ];

    warnings =
      lib.mapAttrsToList
        (
          name: _: "pi-hc-agents agent ${name}: extensions and tools.exclude are not supported by this plugin"
        )
        (
          lib.filterAttrs (
            name: _: managedAgents.${name}.extensions != null || managedAgents.${name}.tools.exclude != null
          ) managedAgents
        );

    home.file = lib.mapAttrs' (
      name: _: lib.nameValuePair "${cfg.configDir}/agents/${name}.md" { text = renderAgent name; }
    ) managedAgents;
  };
}
