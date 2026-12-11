{
  home-manager,
  nixpkgs-unstable,
  piModule,
  pkgs,
}:
let
  evaluate =
    extraModule:
    home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        piModule
        {
          home.stateVersion = "26.05";
          home.username = "test";
          home.homeDirectory = "/home/test";
        }
        extraModule
      ];
    };

  default = evaluate { };

  darwin = home-manager.lib.homeManagerConfiguration {
    pkgs = nixpkgs-unstable.legacyPackages.aarch64-darwin;
    modules = [
      piModule
      {
        home.stateVersion = "26.05";
        home.username = "test";
        home.homeDirectory = "/Users/test";
        services.remote-pi-relay = {
          enable = true;
          port = 8506;
        };
      }
    ];
  };
  darwinEvaluation = builtins.tryEval darwin.config.home.activationPackage.drvPath;
  disabled = evaluate { programs.pi-coding-agent.enable = false; };
  localUpdaterEnabled = evaluate { programs.pi-coding-agent.localUpdater.enable = true; };
  dirGuardDisabled = evaluate { programs.pi-coding-agent.dirGuard.enable = false; };
  watchdogDisabled = evaluate { programs.pi-coding-agent.watchdog.enable = false; };
  watchdogEnabled = evaluate { programs.pi-coding-agent.watchdog.enable = true; };
  watchdogMaxParallel = evaluate { programs.pi-coding-agent.watchdog.maxParallel = 2; };
  watchdogMaxParallelInvalid = builtins.tryEval (
    (evaluate { programs.pi-coding-agent.watchdog.maxParallel = 0; })
    .config.home.sessionVariables.PI_WATCHDOG_MAX_PARALLEL
  );
  planningModelConfigured = evaluate {
    programs.pi-coding-agent.planningModel = "omniroute/personal/main";
  };
  messagingRelayEnabled = evaluate {
    programs.pi-coding-agent.plugins.pi-messaging-relay.enable = true;
  };
  localUpdaterRecoveryModel = "omniroute/personal/main";
  localUpdaterRecoveryModelConfigured = evaluate {
    programs.pi-coding-agent.localUpdater = {
      enable = true;
      recoveryModel = localUpdaterRecoveryModel;
    };
  };
  localUpdaterSshConfigFile = "/run/user/1000/ssh config'quoted";
  localUpdaterSshConfigured = evaluate {
    programs.pi-coding-agent.localUpdater = {
      enable = true;
      ssh.configFile = localUpdaterSshConfigFile;
    };
  };
  localUpdaterSshEnvironment =
    builtins.filter (environment: builtins.match "GIT_SSH_COMMAND=.*" environment != null)
      localUpdaterSshConfigured.config.systemd.user.services.pi-coding-agent-local-update.Service.Environment;
  localUpdaterGitSshCommand = builtins.head localUpdaterSshEnvironment;
  localUpdaterSshUnit =
    localUpdaterSshConfigured.config.xdg.configFile."systemd/user/pi-coding-agent-local-update.service".source;
  escapedLocalUpdaterSshConfigFile = pkgs.lib.escapeShellArg localUpdaterSshConfigFile;
  darwinLocalUpdaterEnabled = home-manager.lib.homeManagerConfiguration {
    pkgs = nixpkgs-unstable.legacyPackages.aarch64-darwin;
    modules = [
      piModule
      {
        home.stateVersion = "26.05";
        home.username = "test";
        home.homeDirectory = "/Users/test";
        programs.pi-coding-agent.localUpdater.enable = true;
      }
    ];
  };
  visionHandoffConfigured = evaluate {
    programs.pi-coding-agent.plugins.pi-vision-handoff.enable = true;
    programs.pi-coding-agent.plugins.pi-vision-handoff.visionModel = "google/gemini-2.5-pro";
  };
  invalidVisionHandoffModel = evaluate {
    programs.pi-coding-agent.plugins.pi-vision-handoff.enable = true;
    programs.pi-coding-agent.plugins.pi-vision-handoff.visionModel = "missing-provider";
  };
  invalidVisionHandoffModelEvaluation = builtins.tryEval (
    builtins.deepSeq invalidVisionHandoffModel.config.home.activationPackage true
  );
  visionHandoffActivation = visionHandoffConfigured.config.home.activation.visionHandoffConfig.data;
  defaultVisionHandoffActivation = default.config.home.activation.visionHandoffConfig.data;
  expectedVisionHandoffConfigPath = "${default.config.programs.pi-coding-agent.configDir}/extensions/pi-vision-handoff.json";
  relayConfigured = evaluate {
    services.remote-pi-relay = {
      enable = true;
      bindHost = "127.0.0.2";
      port = 8506;
      stateDirectory = "${
        if pkgs.stdenv.hostPlatform.isDarwin then "/Users" else "/home"
      }/test/remote-pi-relay-state";
      logLevel = "debug";
      maxCtMiB = 8;
    };
  };
  overridePackage = pkgs.writeShellScriptBin "pi" "exit 0";
  overridden = evaluate { programs.pi-coding-agent.package = overridePackage; };
  settingsOverridden = evaluate {
    programs.pi-coding-agent.settings = {
      theme = "light";
      retry.maxRetries = 3;
      packages = [ "npm:consumer-package" ];
    };
    programs.pi-coding-agent.keybindings."app.tools.expand" = "ctrl+e";
  };
  optimizerConfigured = evaluate {
    programs.pi-coding-agent.plugins.pix-optimizer.enable = true;
    programs.pi-coding-agent.plugins.pix-optimizer.settings = {
      caveman = "micro";
      rtk = true;
      toon = false;
      ponytail = "ultra";
    };
  };
  expectedOptimizerStateFile = (pkgs.formats.json { }).generate "pix-optimizer.json" {
    caveman = "micro";
    rtk = "on";
    toon = "off";
    ponytail = "ultra";
  };
  optimizerConfigSource =
    optimizerConfigured.config.home.file."${optimizerConfigured.config.programs.pi-coding-agent.configDir}/optimizer.json".source;
  blackholeConfigured = evaluate {
    programs.pi-coding-agent.plugins.pi-blackhole.settings = {
      sessionFallback = true;
      model = {
        provider = "omniroute";
        id = "personal/main";
        thinking = "low";
      };
      observerModel = {
        provider = "omniroute";
        id = "personal/compactor";
        thinking = "off";
      };
    };
  };
  expectedBlackholeConfigFile = (pkgs.formats.json { }).generate "pi-blackhole-config.json" {
    compaction = "auto";
    compactionEngine = "blackhole";
    sessionFallback = true;
    model = {
      provider = "omniroute";
      id = "personal/main";
      thinking = "low";
    };
    observerModel = {
      provider = "omniroute";
      id = "personal/compactor";
      thinking = "off";
    };
    observerFallbackModels = [ ];
    reflectorModel = {
      provider = "omniroute";
      id = "personal/compactor";
      thinking = "off";
    };
    reflectorFallbackModels = [ ];
    dropperModel = {
      provider = "omniroute";
      id = "personal/compactor";
      thinking = "off";
    };
    dropperFallbackModels = [ ];
  };
  blackholeConfigSource =
    blackholeConfigured.config.home.file."${blackholeConfigured.config.programs.pi-coding-agent.configDir}/pi-blackhole/pi-blackhole-config.json".source;
  sensitiveGuardConfigured = evaluate {
    programs.pi-coding-agent.plugins.pi-sensitive-guard = {
      enable = true;
      settings.readRedaction.scope = "protectedOnly";
    };
  };
  expectedSensitiveGuardConfig = (pkgs.formats.json { }).generate "pi-sensitive-guard-config.json" {
    enabled = true;
    readRedaction = {
      enabled = true;
      includeShellOutput = true;
      scope = "protectedOnly";
    };
    protectedFileEdits = {
      enabled = false;
    };
  };
  sensitiveGuardWrappedPath = builtins.head (
    builtins.filter (
      p: builtins.match ".*pi-sensitive-guard-wrapped.*" p != null
    ) sensitiveGuardConfigured.config.programs.pi-coding-agent.settings.packages
  );
  pluginsDisabled = evaluate {
    programs.pi-coding-agent.plugins = {
      browser-goblin.enable = false;
      command-code.enable = false;
      pi-mcp-adapter.enable = false;
      pix-optimizer.enable = false;
      pi-blackhole.enable = false;
      pi-sensitive-guard.enable = false;
      pi-herdr-agents.enable = false;
      pi-vision-handoff.enable = false;
      pix-todo.enable = false;
    };
  };
  webAccessConfigured = evaluate {
    programs.pi-coding-agent.plugins.pi-web-access = {
      credentialFiles.openaiApiKey = "/run/secrets/openai-api-key";
      settings.provider = "openai";
    };
  };
  webAccessPathConfigured = evaluate {
    programs.pi-coding-agent.plugins.pi-web-access.credentialFiles.braveApiKey = ./config/models.json;
  };
  rulesEnabled = evaluate { programs.pi-coding-agent.plugins.pi-rules.enable = true; };
  secretWrappedMcp = evaluate {
    programs.pi-coding-agent.plugins.pi-mcp-adapter.enable = true;
    programs.mcp.servers.secret = {
      command = "/bin/secret-mcp";
      args = [ "serve" ];
      env = {
        PUBLIC = "visible";
        TOKEN.file = "/run/secrets/token";
      };
    };
  };
  nativeMcp = evaluate {
    programs.pi-coding-agent.plugins.pi-mcp-adapter.enable = false;
    programs.mcp.servers.secret = {
      command = "/bin/secret-mcp";
      env.TOKEN.file = "/run/secrets/token";
    };
  };
  resolvedAgent = evaluate {
    programs.pi-coding-agent = {
      skills.demo = ./config/agents;
      extensions.demo = ./config/AGENTS.md;
      agents.custom = {
        description = "Resolver check";
        prompt = "Custom prompt.";
        tools.allow = [ "read" ];
        skills = [ "demo" ];
      };
      plugins.pi-herdr-agents.agents.custom = { };
    };
  };
  yamlSafeAgentName = "edge: # [] {}";
  yamlSafeAgent = evaluate {
    programs.pi-coding-agent = {
      agents.${yamlSafeAgentName} = {
        description = "line one:\nline two # []";
        prompt = "Special prompt.";
        tools = {
          allow = [
            "read"
            "bash"
          ];
          exclude = [ ];
        };
      };
      plugins.pi-herdr-agents.agents.${yamlSafeAgentName} = { };
    };
  };
  yamlSafeAgentHomeFile =
    yamlSafeAgent.config.home.file."${yamlSafeAgent.config.programs.pi-coding-agent.configDir}/agents/${yamlSafeAgentName}.md";
  yamlSafeAgentText = yamlSafeAgentHomeFile.text;
  invalidPlugin = evaluate {
    programs.pi-coding-agent.plugins.pi-herdr-agents.agents.missing = { };
  };
  invalidPluginEvaluation = builtins.tryEval (
    builtins.deepSeq invalidPlugin.config.home.activationPackage true
  );
  invalidDisabledMcp = evaluate { programs.mcp.servers.disabled-test.enabled = false; };
  invalidDisabledMcpEvaluation = builtins.tryEval (
    builtins.deepSeq invalidDisabledMcp.config.home.activationPackage true
  );
  invalidWebAccessCredentialName = evaluate {
    programs.pi-coding-agent.plugins.pi-web-access.credentialFiles.notAProviderKey = "/run/secrets/key";
  };
  invalidWebAccessCredentialNameEvaluation = builtins.tryEval (
    builtins.deepSeq invalidWebAccessCredentialName.config.home.activationPackage true
  );
  invalidWebAccessLiteralCredential = evaluate {
    programs.pi-coding-agent.plugins.pi-web-access.settings.openaiApiKey = "must-not-enter-store";
  };
  invalidWebAccessLiteralCredentialEvaluation = builtins.tryEval (
    builtins.deepSeq invalidWebAccessLiteralCredential.config.home.activationPackage true
  );
  # Unquoted plain scalars throughout: 3.7.2 never unquotes frontmatter values.
  expectedStandardsReviewer = ''
    ---
    name: standards-reviewer
    description: Standards reviewer; standards axis
    model: omniroute/personal/standards-reviewer
    thinking: high
    tools: read, grep, find, bash, write
    system-prompt: replace
    session-mode: standalone
    spawning: false
    auto-exit: true
    ---
    ${builtins.readFile ./config/agents/standards-reviewer.md}'';
  renderedDefaultAgentFiles = builtins.sort builtins.lessThan (
    builtins.filter (
      name: pkgs.lib.hasPrefix "${default.config.programs.pi-coding-agent.configDir}/agents/" name
    ) (builtins.attrNames default.config.home.file)
  );
  managedStandardsReviewerFixture = pkgs.writeText "managed-standards-reviewer.md" (
    default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/agents/standards-reviewer.md".text
  );
  yamlSafeAgentFixture = pkgs.writeText "managed-yaml-safe-agent.md" yamlSafeAgentText;
  managedImplementerFixture =
    pkgs.writeText "managed-implementer.md"
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/agents/implementer.md".text;

  pluginLocks = import ./packages/pi-plugin-lock.nix;
  expectedPackage = pkgs.pi-coding-agent;
  expectedDietLsp = pkgs.callPackage ./packages/pi-diet-lsp.nix { };
  expectedDietLspPath = "${expectedDietLsp}";
  expectedCommandCodeProvider = pkgs.callPackage ./packages/pi-commandcode-provider.nix { };
  expectedCommandCodeProviderPath = "${expectedCommandCodeProvider}/lib/node_modules/pi-commandcode-provider";
  expectedEffort = pkgs.callPackage ./packages/pi-effort.nix { };
  expectedEffortPath = "${expectedEffort}/lib/node_modules/@nehlis/pi-effort";
  expectedTimestamps = pkgs.callPackage ./packages/pi-timestamps.nix { };
  expectedTimestampsPath = "${expectedTimestamps}/lib/node_modules/pi-timestamps";
  expectedPiHerdr = pkgs.callPackage ./packages/pi-herdr.nix { };
  expectedPiHerdrPath = "${expectedPiHerdr}/lib/node_modules/@ogulcancelik/pi-herdr";
  expectedPixSudo = pkgs.callPackage ./packages/pix-sudo.nix { };
  expectedPixSudoPath = "${expectedPixSudo}/lib/node_modules/@xynogen/pix-sudo";
  expectedHerdrSudoTask = pkgs.callPackage ./packages/pi-herdr-sudo-task.nix { };
  expectedHerdrSudoTaskPath = "${expectedHerdrSudoTask}/lib/node_modules/pi-herdr-sudo-task";
  expectedRpivAskUser = pkgs.callPackage ./packages/rpiv-ask-user-question.nix { };
  expectedRpivAskUserPath = "${expectedRpivAskUser}/lib/node_modules/@juicesharp/rpiv-ask-user-question";
  expectedHerdrRename = pkgs.callPackage ./packages/pi-herdr-rename.nix { };
  expectedHerdrRenamePath = "${expectedHerdrRename}/lib/node_modules/pi-herdr-rename";
  expectedPiBg = pkgs.callPackage ./packages/pi-bg.nix { };
  expectedPiBgPath = "${expectedPiBg}/lib/node_modules/pi-bg";
  expectedRemotePiRelay = pkgs.callPackage ./packages/remote-pi-relay.nix { };
  expectedVimMode = pkgs.callPackage ./packages/pi-vimmode.nix { };
  expectedVimModePath = "${expectedVimMode}/lib/node_modules/pi-vimmode";
  expectedUsage = pkgs.callPackage ./packages/pi-usage.nix { };
  expectedUsagePath = "${expectedUsage}/lib/node_modules/@narumitw/pi-usage";
  expectedMcpAdapter = pkgs.callPackage ./packages/pi-mcp-adapter.nix { };
  expectedMcpAdapterPath = "${expectedMcpAdapter}/lib/node_modules/pi-mcp-adapter";
  expectedBrowserExecutable =
    if pkgs.stdenv.hostPlatform.isDarwin then
      "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    else
      "${pkgs.chromium}/bin/chromium";
  expectedBrowserGoblin = pkgs.callPackage ./packages/browser-goblin.nix {
    browserExecutable = expectedBrowserExecutable;
  };
  expectedBrowserGoblinPath = "${expectedBrowserGoblin}/lib/node_modules/browser-goblin";
  expectedPixOptimizer = pkgs.callPackage ./packages/pix-optimizer.nix { };
  expectedPixOptimizerPath = "${expectedPixOptimizer}/lib/node_modules/@xynogen/pix-optimizer";
  expectedPixTools = pkgs.callPackage ./packages/pix-tools.nix { };
  expectedPixToolsRoot = "${expectedPixTools}/lib/node_modules/pix-tools/node_modules/@xynogen";
  expectedPixToolNames = [
    "pretty"
    "data"
    "read"
    "write"
    "edit"
    "ls"
    "find"
    "footer"
    "grep"
  ];
  # pix-footer is default-off (2s git status polling, wide footer); still part of the tool set.
  expectedPixEnabledToolNames = builtins.filter (name: name != "footer") expectedPixToolNames;
  expectedPixToolPaths = map (
    name: "${expectedPixToolsRoot}/pix-${name}"
  ) expectedPixEnabledToolNames;
  expectedPixAllToolPaths = map (name: "${expectedPixToolsRoot}/pix-${name}") expectedPixToolNames;
  # pix-todo ships in the same pix-tools workspace but registers through the
  # plugin registry (replacing pi-todo-herdr), not the pixToolPackages map.
  expectedPixTodoPath = "${expectedPixToolsRoot}/pix-todo";
  expectedPixPrettyPath = "${expectedPixToolsRoot}/pix-pretty";
  expectedBlackhole = pkgs.callPackage ./packages/pi-blackhole.nix { };
  expectedBlackholePath = "${expectedBlackhole}/lib/node_modules/pi-blackhole";
  expectedSensitiveGuard = pkgs.callPackage ./packages/pi-sensitive-guard.nix { };
  expectedSensitiveGuardPath = "${expectedSensitiveGuard}/lib/node_modules/pi-sensitive-guard";
  expectedPromptTemplateModel = pkgs.callPackage ./packages/pi-prompt-template-model.nix { };
  expectedPromptTemplateModelPath = "${expectedPromptTemplateModel}/lib/node_modules/pi-prompt-template-model";
  expectedRules = pkgs.callPackage ./packages/pi-rules.nix { };
  expectedRulesPath = "${expectedRules}/lib/node_modules/@tigorhutasuhut/pi-rules";
  expectedWebAccess = pkgs.callPackage ./packages/pi-web-access.nix { };
  expectedWebAccessPath = "${expectedWebAccess}/lib/node_modules/pi-web-access";
  expectedHerdrAgents = pkgs.callPackage ./packages/pi-herdr-agents.nix { };
  expectedHerdrAgentsPath = "${expectedHerdrAgents}/lib/node_modules/pi-herdr-agents";
  expectedHcAgents = pkgs.callPackage ./packages/pi-hc-agents.nix { };
  expectedHcAgentsPath = "${expectedHcAgents}/lib/node_modules/@johnnywu/pi-herdr-agents";
  expectedVisionHandoff = pkgs.callPackage ./packages/pi-vision-handoff.nix { };
  expectedVisionHandoffPath = "${expectedVisionHandoff}/lib/node_modules/pi-vision-handoff";
  expectedVisionHandoffConfigUpdater =
    pkgs.callPackage ./packages/pi-vision-handoff-config-updater.nix
      { };
  expectedSupiContext = pkgs.callPackage ./packages/supi-context.nix { };
  expectedSupiContextPath = "${expectedSupiContext}/lib/node_modules/@mrclrchtr/supi-context";
  expectedSupiContextExtension = "${expectedSupiContextPath}/src/extension.ts";
  expectedSupiExtras = pkgs.callPackage ./packages/supi-extras.nix { };
  expectedSupiExtrasPath = "${expectedSupiExtras}/lib/node_modules/@mrclrchtr/supi-extras";
  expectedOscclip = pkgs.oscclip;
  expectedRtk = pkgs.rtk;
  expectedToon = pkgs.callPackage ./packages/toon.nix { };
  expectedWritingForAgents = default.config.programs.pi-coding-agent.skills.writing-for-agents;
  expectedModels = builtins.fromJSON (builtins.readFile ./config/models.json);
  secretWrappedMcpConfig =
    secretWrappedMcp.config.home.file."${secretWrappedMcp.config.programs.pi-coding-agent.configDir}/mcp-adapter.json".source;
  webAccessConfigSource =
    webAccessConfigured.config.home.file."${webAccessConfigured.config.programs.pi-coding-agent.configDir}/web-search.json".source;
  expectedWebAccessConfigFile = (pkgs.formats.json { }).generate "web-search.json" {
    openaiApiKey = "!${pkgs.coreutils}/bin/cat /run/secrets/openai-api-key";
    provider = "openai";
  };
  expectedPlanningPrompts =
    default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/prompts".source;
in
{
  diet-lsp = expectedDietLsp;
  command-code = expectedCommandCodeProvider;
  pi-effort = expectedEffort;
  pi-timestamps = expectedTimestamps;
  pi-herdr = expectedPiHerdr;
  pi-herdr-sudo-task = expectedHerdrSudoTask;
  pi-herdr-rename = expectedHerdrRename;
  pi-bg = expectedPiBg;
  remote-pi-relay = expectedRemotePiRelay;
  pi-vimmode = expectedVimMode;
  pi-usage = expectedUsage;
  mcp-adapter = expectedMcpAdapter;
  browser-goblin = expectedBrowserGoblin;
  pix-optimizer = expectedPixOptimizer;
  pix-tools = expectedPixTools;
  pix-sudo = expectedPixSudo;
  rpiv-ask-user-question = expectedRpivAskUser;
  pi-blackhole = expectedBlackhole;
  pi-sensitive-guard = expectedSensitiveGuard;
  prompt-template-model = expectedPromptTemplateModel;
  rules = expectedRules;
  web-access = expectedWebAccess;
  pi-herdr-agents = expectedHerdrAgents;
  pi-hc-agents = expectedHcAgents;
  vision-handoff = expectedVisionHandoff;
  supi-context = expectedSupiContext;
  supi-extras = expectedSupiExtras;

  module-evaluation =
    assert default.config.programs.pi-coding-agent.enable;
    assert darwinEvaluation.success;
    assert
      darwin.config.programs.pi-coding-agent.plugins.browser-goblin.executablePath
      == "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
    assert darwin.config.services.remote-pi-relay.enable;
    assert darwin.config.services.remote-pi-relay.port == 8506;
    assert
      darwin.config.launchd.agents.remote-pi-relay.config.EnvironmentVariables.REMOTEPI_RELAY_HOST
      == "127.0.0.1";
    assert
      darwin.config.launchd.agents.remote-pi-relay.config.EnvironmentVariables.REMOTEPI_RELAY_PORT
      == "8506";
    assert
      darwin.config.launchd.agents.remote-pi-relay.config.EnvironmentVariables.REMOTEPI_MESH_DB_PATH
      == "/Users/test/Library/Application Support/remote-pi-relay/mesh.db";
    assert relayConfigured.config.services.remote-pi-relay.package == expectedRemotePiRelay;
    assert relayConfigured.config.services.remote-pi-relay.bindHost == "127.0.0.2";
    assert relayConfigured.config.services.remote-pi-relay.port == 8506;
    assert relayConfigured.config.services.remote-pi-relay.logLevel == "debug";
    assert relayConfigured.config.services.remote-pi-relay.maxCtMiB == 8;
    assert
      if pkgs.stdenv.hostPlatform.isLinux then
        builtins.elem "REMOTEPI_RELAY_HOST=127.0.0.2" relayConfigured.config.systemd.user.services.remote-pi-relay.Service.Environment
      else
        relayConfigured.config.launchd.agents.remote-pi-relay.config.EnvironmentVariables.REMOTEPI_RELAY_HOST
        == "127.0.0.2";
    assert expectedBrowserGoblin.agentBrowserVersion == pkgs.agent-browser.version;
    assert !disabled.config.programs.pi-coding-agent.enable;
    assert !default.config.programs.pi-coding-agent.localUpdater.enable;
    assert default.config.programs.pi-coding-agent.localUpdater.ssh.configFile == null;
    assert localUpdaterEnabled.config.programs.pi-coding-agent.localUpdater.enable;
    assert
      localUpdaterSshConfigured.config.programs.pi-coding-agent.localUpdater.ssh.configFile
      == localUpdaterSshConfigFile;
    assert builtins.length localUpdaterSshEnvironment == 1;
    assert builtins.match "GIT_SSH_COMMAND=[^[:space:]]+" localUpdaterGitSshCommand != null;
    assert !(darwinLocalUpdaterEnabled.config.systemd.user.services ? pi-coding-agent-local-update);
    assert !(darwinLocalUpdaterEnabled.config.systemd.user.timers ? pi-coding-agent-local-update);
    assert
      localUpdaterEnabled.config.systemd.user.timers.pi-coding-agent-local-update.Timer.OnCalendar
      == "*-*-* 03:00:00";
    assert localUpdaterEnabled.config.systemd.user.timers.pi-coding-agent-local-update.Timer.Persistent;
    assert
      localUpdaterEnabled.config.systemd.user.timers.pi-coding-agent-local-update.Install.WantedBy
      == [ "timers.target" ];
    assert
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.Type
      == "oneshot";
    assert
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.ProtectHome
      == "read-only";
    assert
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.UMask
      == "0077";
    assert
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.TimeoutStartSec
      == "6h";
    assert builtins.elem "XDG_CACHE_HOME=/home/test/.local/state/pi-coding-agent-local-update/cache"
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.Environment;
    assert builtins.elem
      "npm_config_cache=/home/test/.local/state/pi-coding-agent-local-update/cache/npm"
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.Environment;
    assert builtins.elem "PI_OFFLINE=1"
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.Environment;
    assert
      !builtins.elem "LOCAL_UPDATE_RECOVERY_MODEL=${localUpdaterRecoveryModel}" localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.Environment;
    assert builtins.elem "LOCAL_UPDATE_RECOVERY_MODEL=${localUpdaterRecoveryModel}"
      localUpdaterRecoveryModelConfigured.config.systemd.user.services.pi-coding-agent-local-update.Service.Environment;
    assert builtins.elem "PI_TELEMETRY=0"
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.Environment;
    assert
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.ProtectSystem
      == "strict";
    assert
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.PrivateTmp;
    assert
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.NoNewPrivileges;
    assert
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.LockPersonality;
    assert
      localUpdaterEnabled.config.systemd.user.services.pi-coding-agent-local-update.Service.RestrictSUIDSGID;
    assert default.config.programs.pi-coding-agent.package == expectedPackage;
    assert
      default.config.programs.pi-coding-agent.settings == {
        defaultProvider = "omniroute";
        defaultModel = "personal/main";
        defaultThinkingLevel = "high";
        quietStartup = true;
        theme = "dark";
        hideThinkingBlock = false;
        showCacheMissNotices = false;
        defaultTools = [ "+codemode" ];
        compaction = {
          enabled = true;
          reserveTokens = 128000;
          keepRecentTokens = 20000;
        };
        retry.provider.timeoutMs = 300000;
        projectServers = "allow";
        extensions = [ "-builtin:mcp" ];
        packages = [
          expectedCommandCodeProviderPath
          expectedEffortPath
          expectedTimestampsPath
          expectedPiHerdrPath
          expectedPixSudoPath
          expectedRpivAskUserPath
          # herdr-sudo-task is default-off; path only present when explicitly enabled.
          expectedHerdrRenamePath
          expectedPiBgPath
          expectedVimModePath
          expectedUsagePath
          expectedMcpAdapterPath
          expectedBrowserGoblinPath
        ]
        ++ [
          expectedBlackholePath
          # guard is default-off; wrapped path only present when explicitly enabled.
          expectedPromptTemplateModelPath
          expectedPixTodoPath
          expectedRulesPath
          expectedWebAccessPath
          expectedHerdrAgentsPath
          expectedHcAgentsPath
          expectedVisionHandoffPath
          expectedSupiContextExtension
          expectedSupiExtrasPath
        ]
        ++ expectedPixToolPaths;
      };
    assert builtins.elem expectedOscclip default.config.home.packages;
    assert !(builtins.elem expectedRtk default.config.home.packages);
    assert builtins.elem expectedRtk optimizerConfigured.config.home.packages;
    assert !(builtins.elem expectedRtk pluginsDisabled.config.home.packages);
    assert !(builtins.elem expectedToon default.config.home.packages);
    assert builtins.elem expectedToon optimizerConfigured.config.home.packages;
    assert !(builtins.elem expectedToon pluginsDisabled.config.home.packages);
    assert !default.config.programs.pi-coding-agent.plugins.diet-lsp.enable;
    assert default.config.programs.pi-coding-agent.plugins.command-code.enable;
    assert !(default.config.home.sessionVariables ? REMOTE_PI_RELAY);
    assert !(default.config.home.activation ? remotePiConfig);
    assert
      default.config.programs.pi-coding-agent.plugins.pi-vision-handoff.visionModel
      == "omniroute/personal/main";
    assert
      default.config.programs.pi-coding-agent.plugins.pi-vision-handoff.fallbackModels == [
        "omniroute/bareksa/main"
      ];
    assert
      visionHandoffConfigured.config.programs.pi-coding-agent.plugins.pi-vision-handoff.visionModel
      == "google/gemini-2.5-pro";
    assert pkgs.lib.hasInfix "omniroute/personal/main" defaultVisionHandoffActivation;
    assert pkgs.lib.hasInfix "omniroute/bareksa/main" visionHandoffActivation;
    assert !invalidVisionHandoffModelEvaluation.success;
    assert default.config.home.activation ? visionHandoffConfig;
    assert default.config.programs.pi-coding-agent.plugins.pi-vision-handoff.enable;
    assert visionHandoffConfigured.config.home.activation ? visionHandoffConfig;
    assert !(pluginsDisabled.config.home.activation ? visionHandoffConfig);
    assert pkgs.lib.hasInfix expectedVisionHandoffConfigPath visionHandoffActivation;
    assert
      !(pkgs.lib.hasInfix "${default.config.home.homeDirectory}/${expectedVisionHandoffConfigPath}" visionHandoffActivation);
    assert !(default.config.home.sessionVariables ? C2C_BIN);
    assert default.config.home.sessionVariables.PI_OFFLINE == "1";
    assert default.config.home.sessionVariables.PLAYWRIGHT_EXECUTABLE_PATH == expectedBrowserExecutable;
    assert
      default.config.programs.pi-coding-agent.keybindings == {
        "app.tools.expand" = "ctrl+o";
        "tui.editor.cursorLeft" = "left";
      };
    assert default.config.programs.pi-coding-agent.models == expectedModels;
    assert default.config.programs.pi-coding-agent.context == ./config/AGENTS.md;
    # Adapter is default-on (lazy servers + idle stop); native MCP when disabled.
    assert default.config.programs.pi-coding-agent.plugins.pi-mcp-adapter.enable;
    assert default.config.programs.pi-coding-agent.settings.projectServers == "allow";
    assert default.config.programs.pi-coding-agent.settings.extensions == [ "-builtin:mcp" ];
    assert !nativeMcp.config.programs.pi-coding-agent.plugins.pi-mcp-adapter.enable;
    assert !(nativeMcp.config.programs.pi-coding-agent.settings ? projectServers);
    assert !(nativeMcp.config.programs.pi-coding-agent.settings ? extensions);
    assert builtins.elem "${nativeMcp.config.programs.pi-coding-agent.configDir}/mcp.json" (
      builtins.attrNames nativeMcp.config.home.file
    );
    assert
      !(
        nativeMcp.config.home.file
          ? "${nativeMcp.config.programs.pi-coding-agent.configDir}/mcp-adapter.json"
      );
    assert secretWrappedMcp.config.programs.pi-coding-agent.settings.extensions == [ "-builtin:mcp" ];
    assert secretWrappedMcp.config.programs.pi-coding-agent.settings.projectServers == "allow";
    assert default.config.programs.pi-coding-agent.plugins.pi-mcp-adapter.enableMcpIntegration;
    assert default.config.programs.pi-coding-agent.plugins.pi-blackhole.enable;
    # guard is default-off (enabled explicitly in sensitiveGuardConfigured).
    assert !default.config.programs.pi-coding-agent.plugins.pi-sensitive-guard.enable;
    assert default.config.programs.pi-coding-agent.plugins.pix-sudo.enable;
    # pi-herdr-sudo-task is default-off — superseded by pix-sudo's sudo_run;
    # store path only present when explicitly enabled.
    assert
      builtins.length (
        builtins.filter (
          p: builtins.match ".*pi-herdr-sudo-task.*" p != null
        ) default.config.programs.pi-coding-agent.settings.packages
      ) == 0;
    assert !default.config.programs.pi-coding-agent.plugins.pi-herdr-sudo-task.enable;
    assert !default.config.programs.pi-coding-agent.plugins.pix-optimizer.enable;
    assert builtins.all (
      name: default.config.programs.pi-coding-agent.plugins."pix-${name}".enable
    ) expectedPixEnabledToolNames;
    assert !default.config.programs.pi-coding-agent.plugins.pix-footer.enable;
    assert
      !(builtins.elem "${expectedPixToolsRoot}/pix-footer" default.config.programs.pi-coding-agent.settings.packages);
    # pi-sensitive-guard is default-off (allOutput redaction mangles ls/nix-hash
    # output); wrapped path must be absent from the default package list.
    # store path differs from the unwrapped package, so assert by pattern.
    assert
      builtins.length (
        builtins.filter (
          p: builtins.match ".*pi-sensitive-guard.*" p != null
        ) default.config.programs.pi-coding-agent.settings.packages
      ) == 0;
    assert
      builtins.length (
        builtins.filter (
          p: builtins.match ".*pi-blackhole.*" p != null
        ) default.config.programs.pi-coding-agent.settings.packages
      ) == 1;
    assert builtins.all (
      path: builtins.elem path default.config.programs.pi-coding-agent.settings.packages
    ) expectedPixToolPaths;
    assert default.config.programs.pi-coding-agent.plugins.pi-rules.enable;
    assert builtins.elem expectedRulesPath default.config.programs.pi-coding-agent.settings.packages;
    assert builtins.elem expectedRulesPath
      rulesEnabled.config.programs.pi-coding-agent.settings.packages;
    assert
      default.config.programs.pi-coding-agent.plugins.pix-optimizer.settings == {
        caveman = "ultra";
        rtk = false;
        toon = true;
        ponytail = "full";
      };
    assert
      optimizerConfigured.config.programs.pi-coding-agent.plugins.pix-optimizer.settings == {
        caveman = "micro";
        rtk = true;
        toon = false;
        ponytail = "ultra";
      };
    assert optimizerConfigSource == expectedOptimizerStateFile;
    assert
      !(default.config.home.file ? "${default.config.programs.pi-coding-agent.configDir}/optimizer.json");
    assert
      default.config.programs.pi-coding-agent.plugins.pi-blackhole.settings == {
        compaction = "auto";
        compactionEngine = "blackhole";
        sessionFallback = false;
        model = {
          provider = "omniroute";
          id = "personal/compactor";
          thinking = "off";
          cooldownHours = null;
        };
        observerModel = {
          provider = "omniroute";
          id = "personal/compactor";
          thinking = "off";
          cooldownHours = null;
        };
        observerFallbackModels = [ ];
        reflectorModel = {
          provider = "omniroute";
          id = "personal/compactor";
          thinking = "off";
          cooldownHours = null;
        };
        reflectorFallbackModels = [ ];
        dropperModel = {
          provider = "omniroute";
          id = "personal/compactor";
          thinking = "off";
          cooldownHours = null;
        };
        dropperFallbackModels = [ ];
      };
    assert
      blackholeConfigured.config.programs.pi-coding-agent.plugins.pi-blackhole.settings.model.id
      == "personal/main";
    assert blackholeConfigSource == expectedBlackholeConfigFile;
    assert
      sensitiveGuardConfigured.config.programs.pi-coding-agent.plugins.pi-sensitive-guard.settings.readRedaction.scope
      == "protectedOnly";
    # guard enabled explicitly here → wrapped path present
    assert
      builtins.length (
        builtins.filter (
          p: builtins.match ".*pi-sensitive-guard.*" p != null
        ) sensitiveGuardConfigured.config.programs.pi-coding-agent.settings.packages
      ) == 1;
    assert webAccessConfigSource == expectedWebAccessConfigFile;
    assert
      webAccessPathConfigured.config.programs.pi-coding-agent.plugins.pi-web-access.credentialFiles.braveApiKey
      == ./config/models.json;
    assert
      !(
        default.config.home.file ? "${default.config.programs.pi-coding-agent.configDir}/web-search.json"
      );
    assert !(blackholeConfigured.config.home.sessionVariables ? PI_BLACKHOLE_CONFIG_PATH);
    assert default.config.programs.mcp.enable;
    assert !(default.config.programs.mcp.servers ? open-design);
    assert
      default.config.programs.pi-coding-agent.extensions.artifact-preview
      == ./config/extensions/artifact-preview;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/artifact-preview".source
      == ./config/extensions/artifact-preview;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/artifact-preview".force;
    assert
      default.config.programs.pi-coding-agent.extensions.dev-journal == ./config/extensions/dev-journal;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/dev-journal".source
      == ./config/extensions/dev-journal;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/dev-journal".force;
    assert
      default.config.programs.pi-coding-agent.extensions.lazy-tools == ./config/extensions/lazy-tools;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/lazy-tools".source
      == ./config/extensions/lazy-tools;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/lazy-tools".force;
    assert
      default.config.programs.pi-coding-agent.extensions.env-loader == ./config/extensions/env-loader;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/env-loader".source
      == ./config/extensions/env-loader;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/env-loader".force;
    assert
      default.config.programs.pi-coding-agent.extensions.no-until-loop
      == ./config/extensions/no-until-loop;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/no-until-loop".source
      == ./config/extensions/no-until-loop;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/no-until-loop".force;
    assert
      default.config.programs.pi-coding-agent.extensions.dir-guard == ./config/extensions/dir-guard;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/dir-guard".force;
    assert builtins.elem "/nix/store/*" default.config.programs.pi-coding-agent.dirGuard.allowedPaths;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/dir-guard.json".source
      == (pkgs.formats.json { }).generate "dir-guard.json" {
        allow = default.config.programs.pi-coding-agent.dirGuard.allowedPaths;
      };
    assert !(dirGuardDisabled.config.programs.pi-coding-agent.extensions or { } ? dir-guard);
    assert
      !(
        dirGuardDisabled.config.home.file
          ? "${dirGuardDisabled.config.programs.pi-coding-agent.configDir}/dir-guard.json"
      );
    assert
      default.config.programs.pi-coding-agent.extensions.glossary-loader
      == ./config/extensions/glossary-loader;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/glossary-loader".source
      == ./config/extensions/glossary-loader;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/glossary-loader".force;
    assert
      nativeMcp.config.programs.pi-coding-agent.extensions.project-mcp-json
      == ./config/extensions/project-mcp-json;
    assert
      nativeMcp.config.home.file."${nativeMcp.config.programs.pi-coding-agent.configDir}/extensions/project-mcp-json".force;
    # Adapter already reads .mcp.json; loading both would register servers twice.
    assert !(secretWrappedMcp.config.programs.pi-coding-agent.extensions ? project-mcp-json);
    assert
      !(
        secretWrappedMcp.config.home.file
          ? "${secretWrappedMcp.config.programs.pi-coding-agent.configDir}/extensions/project-mcp-json"
      );
    assert
      default.config.programs.pi-coding-agent.extensions.bash-loop-guard
      == ./config/extensions/bash-loop-guard;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/bash-loop-guard".source
      == ./config/extensions/bash-loop-guard;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/extensions/bash-loop-guard".force;
    # idle-compact disabled upstream: pi-blackhole owns compaction.
    assert !default.config.programs.pi-coding-agent.idleCompact.enable;
    assert !(default.config.programs.pi-coding-agent.extensions or { } ? pi-idle-compact);
    assert
      !(
        default.config.home.file
          ? "${default.config.programs.pi-coding-agent.configDir}/extensions/pi-idle-compact"
      );
    assert !(default.config.home.sessionVariables ? PI_IDLE_COMPACT_THRESHOLD_TOKENS);
    assert !(default.config.home.sessionVariables ? PI_IDLE_COMPACT_DELAY_MS);
    # watchdog is on by default (inert until /watchdog is invoked); opt-out works.
    assert default.config.programs.pi-coding-agent.watchdog.enable;
    assert
      default.config.programs.pi-coding-agent.extensions.drain-watchdog
      == ./config/extensions/drain-watchdog;
    assert default.config.programs.pi-coding-agent.watchdog.maxParallel == 4;
    assert default.config.home.sessionVariables.PI_WATCHDOG_MAX_PARALLEL == "4";
    assert watchdogMaxParallel.config.home.sessionVariables.PI_WATCHDOG_MAX_PARALLEL == "2";
    assert !watchdogMaxParallelInvalid.success;
    assert !watchdogDisabled.config.programs.pi-coding-agent.watchdog.enable;
    assert !(watchdogDisabled.config.programs.pi-coding-agent.extensions or { } ? drain-watchdog);
    assert
      !(
        watchdogDisabled.config.home.file
          ? "${watchdogDisabled.config.programs.pi-coding-agent.configDir}/extensions/drain-watchdog"
      );
    assert
      watchdogEnabled.config.programs.pi-coding-agent.extensions.drain-watchdog
      == ./config/extensions/drain-watchdog;
    assert
      watchdogEnabled.config.home.file."${watchdogEnabled.config.programs.pi-coding-agent.configDir}/extensions/drain-watchdog".source
      == ./config/extensions/drain-watchdog;
    assert
      watchdogEnabled.config.home.file."${watchdogEnabled.config.programs.pi-coding-agent.configDir}/extensions/drain-watchdog".force;
    assert !default.config.programs.pi-coding-agent.plugins.pi-messaging-relay.enable;
    assert !(default.config.home.sessionVariables ? PI_MESSAGING_RELAY_URL);
    assert !default.config.home.activation ? messagingRelayConfig;
    assert messagingRelayEnabled.config.programs.pi-coding-agent.plugins.pi-messaging-relay.enable;
    assert builtins.any (
      p: builtins.match ".*pi-messaging-relay-extension.*" p != null
    ) messagingRelayEnabled.config.programs.pi-coding-agent.settings.packages;
    assert !(messagingRelayEnabled.config.home.sessionVariables ? PI_MESSAGING_RELAY_URL);
    assert
      messagingRelayEnabled.config.programs.pi-coding-agent.plugins.pi-messaging-relay.url
      == "http://127.0.0.1:43127";
    assert messagingRelayEnabled.config.home.activation ? messagingRelayConfig;
    assert
      messagingRelayEnabled.config.programs.pi-coding-agent.plugins.pi-messaging-relay.secretFile == null;
    assert (
      let
        relaySecret = evaluate {
          programs.pi-coding-agent.plugins.pi-messaging-relay = {
            enable = true;
            url = "http://127.0.0.1:49999";
            secretFile = "/run/secrets/pi-messaging-relay-secret";
          };
        };
      in
      relaySecret.config.programs.pi-coding-agent.plugins.pi-messaging-relay.secretFile
      == "/run/secrets/pi-messaging-relay-secret"
      && builtins.match ".*49999.*" relaySecret.config.home.activation.messagingRelayConfig.data != null
      &&
        builtins.match ".*/run/secrets/pi-messaging-relay-secret.*" relaySecret.config.home.activation.messagingRelayConfig.data
        != null
    );
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/AGENTS.md".source
      == ./config/AGENTS.md;
    assert builtins.pathExists (
      default.config.programs.pi-coding-agent.skills.writing-for-agents + "/SKILL.md"
    );
    assert builtins.pathExists (default.config.programs.pi-coding-agent.skills.wait-what + "/SKILL.md");
    # pick-ui-library is patched to auto-trigger: no manual-only flag, our description.
    let
      pickUiLibrarySkillMd = builtins.readFile (
        default.config.programs.pi-coding-agent.skills.pick-ui-library + "/SKILL.md"
      );
    in
    assert !(pkgs.lib.hasInfix "disable-model-invocation" pickUiLibrarySkillMd);
    assert pkgs.lib.hasInfix "and none is picked yet" pickUiLibrarySkillMd;
    assert builtins.pathExists (default.config.programs.pi-coding-agent.skills.wizard + "/SKILL.md");
    assert builtins.pathExists (
      default.config.programs.pi-coding-agent.skills.to-questionnaire + "/SKILL.md"
    );
    # to-tickets carries the granularity-cap patch; assert its markers survive rendering.
    let
      toTicketsSkillMd = builtins.readFile (
        default.config.programs.pi-coding-agent.skills.to-tickets + "/SKILL.md"
      );
    in
    assert pkgs.lib.hasInfix "exactly ONE acceptance criterion" toTicketsSkillMd;
    assert pkgs.lib.hasInfix "carve the overflow into a new ticket" toTicketsSkillMd;
    assert pkgs.lib.hasInfix "genuinely cannot finish without it" toTicketsSkillMd;
    assert pkgs.lib.hasInfix "never layer-only" toTicketsSkillMd;
    assert pkgs.lib.hasInfix "route it ready-for-human at slicing time" toTicketsSkillMd;
    assert pkgs.lib.hasInfix "MUST carry the ready-for-agent marker" toTicketsSkillMd;
    assert pkgs.lib.hasInfix "gh issue create --label ready-for-agent" toTicketsSkillMd;
    # wayfinder and to-spec carry the integration-branch patch.
    assert pkgs.lib.hasInfix "git push origin integration/<slug>:integration/<slug>" (
      builtins.readFile (default.config.programs.pi-coding-agent.skills.wayfinder + "/SKILL.md")
    );
    assert pkgs.lib.hasInfix "mention that same branch in the spec issue body" (
      builtins.readFile (default.config.programs.pi-coding-agent.skills.to-spec + "/SKILL.md")
    );
    # ponytail: assert required/excluded skills only; upstream additions must not block input updates.
    assert !(default.config.programs.pi-coding-agent.skills ? tuxedo-todo);
    assert !(default.config.programs.pi-coding-agent.skills ? design-an-interface);
    assert !(default.config.programs.pi-coding-agent.skills ? request-refactor-plan);
    assert !(default.config.programs.pi-coding-agent.skills ? edit-article);
    assert !(default.config.programs.pi-coding-agent.skills ? dynamic-workflow);
    assert !(default.config.programs.pi-coding-agent.skills ? codebase-pattern-preview);
    assert !(default.config.programs.pi-coding-agent.skills ? feature-contract-preview);
    # resolving-merge-conflicts was deleted upstream (2026-09-24); must not come back via mapping.
    assert !(default.config.programs.pi-coding-agent.skills ? resolving-merge-conflicts);
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/rules".source
      == ./config/rules;
    assert builtins.pathExists (
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/rules".source
      + "/astro-docs-authoring.md"
    );
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/skills".source.entries.writing-for-agents
      == default.config.programs.pi-coding-agent.skills.writing-for-agents;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/skills".source.entries.agents-load
      == ./config/skills/agents-load;
    assert default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/skills".force;
    assert builtins.length (builtins.attrNames default.config.programs.pi-coding-agent.agents) == 3;
    # Exactly the three managed agent files are rendered; removed agents stay gone.
    assert
      renderedDefaultAgentFiles == [
        "${default.config.programs.pi-coding-agent.configDir}/agents/deep-reviewer.md"
        "${default.config.programs.pi-coding-agent.configDir}/agents/implementer.md"
        "${default.config.programs.pi-coding-agent.configDir}/agents/standards-reviewer.md"
      ];
    assert !(builtins.hasAttr "frontier-implementer" default.config.programs.pi-coding-agent.agents);
    assert !(builtins.hasAttr "frontier-reviewer" default.config.programs.pi-coding-agent.agents);
    assert !(builtins.hasAttr "reviewer" default.config.programs.pi-coding-agent.agents);
    assert
      default.config.programs.pi-coding-agent.agents.implementer.model
      == "omniroute/personal/implementer";
    assert
      default.config.programs.pi-coding-agent.agents.deep-reviewer.model
      == "omniroute/personal/deep-reviewer";
    assert default.config.programs.pi-coding-agent.agents.deep-reviewer.effort == "high";
    assert
      default.config.programs.pi-coding-agent.agents.standards-reviewer.model
      == "omniroute/personal/standards-reviewer";
    assert default.config.programs.pi-coding-agent.agents.standards-reviewer.effort == "high";
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/agents/standards-reviewer.md".text
      == expectedStandardsReviewer;
    assert
      resolvedAgent.config.home.file."${resolvedAgent.config.programs.pi-coding-agent.configDir}/agents/custom.md".text
      == ''
        ---
        name: custom
        description: Resolver check
        tools: read
        system-prompt: replace
        session-mode: standalone
        spawning: false
        auto-exit: true
        skills: demo
        ---
        Custom prompt.'';
    assert
      yamlSafeAgentText == ''
        ---
        name: edge: # [] {}
        description: line one: line two # []
        tools: read, bash
        system-prompt: replace
        session-mode: standalone
        spawning: false
        auto-exit: true
        ---
        Special prompt.'';
    assert
      resolvedAgent.config.home.file."${resolvedAgent.config.programs.pi-coding-agent.configDir}/skills".source.entries.demo
      == ./config/agents;
    assert !invalidPluginEvaluation.success;
    assert !invalidDisabledMcpEvaluation.success;
    assert !invalidWebAccessCredentialNameEvaluation.success;
    assert !invalidWebAccessLiteralCredentialEvaluation.success;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/prompts".source
      == expectedPlanningPrompts;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/prompts".force;
    let
      planningWayfinder = builtins.readFile (expectedPlanningPrompts + "/planning/wayfinder.md");
      planningSpec = builtins.readFile (expectedPlanningPrompts + "/planning/to-spec.md");
      planningTickets = builtins.readFile (expectedPlanningPrompts + "/planning/to-tickets.md");
      planningMocks = builtins.readFile (expectedPlanningPrompts + "/planning/wayfinder-with-mocks.md");
    in
    assert pkgs.lib.hasInfix "model: omniroute/personal/planner" planningWayfinder;
    assert pkgs.lib.hasInfix "skill: wayfinder" planningWayfinder;
    assert pkgs.lib.hasInfix "model: omniroute/personal/planner" planningSpec;
    assert pkgs.lib.hasInfix "skill: to-spec" planningSpec;
    assert pkgs.lib.hasInfix "model: omniroute/personal/planner" planningTickets;
    assert pkgs.lib.hasInfix "skill: to-tickets" planningTickets;
    assert pkgs.lib.hasInfix "model: omniroute/personal/planner" planningMocks;
    assert pkgs.lib.hasInfix "skill: wayfinder-with-mocks" planningMocks;
    let
      planningModelPrompts =
        planningModelConfigured.config.home.file."${planningModelConfigured.config.programs.pi-coding-agent.configDir}/prompts".source;
    in
    assert pkgs.lib.hasInfix "model: omniroute/personal/main" (
      builtins.readFile (planningModelPrompts + "/planning/wayfinder.md")
    );
    assert pkgs.lib.hasInfix "model: omniroute/personal/main" (
      builtins.readFile (planningModelPrompts + "/planning/wayfinder-with-mocks.md")
    );
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/templates/drain".source
      == ./config/templates/drain;
    assert
      default.config.home.file."${default.config.programs.pi-coding-agent.configDir}/templates/drain".force;
    assert
      default.config.home.file ? "${default.config.programs.pi-coding-agent.configDir}/mcp-adapter.json";
    assert !(default.config.xdg.configFile ? "mcp/mcp.json");
    assert builtins.elem expectedPackage default.config.home.packages;
    assert
      !(builtins.elem disabled.config.programs.pi-coding-agent.package disabled.config.home.packages);
    assert !(builtins.elem expectedOscclip disabled.config.home.packages);
    assert
      !(
        disabled.config.home.file ? "${disabled.config.programs.pi-coding-agent.configDir}/settings.json"
      );
    assert
      !(
        disabled.config.home.file ? "${disabled.config.programs.pi-coding-agent.configDir}/keybindings.json"
      );
    assert
      !(disabled.config.home.file ? "${disabled.config.programs.pi-coding-agent.configDir}/models.json");
    assert
      !(disabled.config.home.file ? "${disabled.config.programs.pi-coding-agent.configDir}/AGENTS.md");
    assert
      !(
        disabled.config.home.file ? "${disabled.config.programs.pi-coding-agent.configDir}/mcp-adapter.json"
      );
    assert
      !(
        disabled.config.home.file
          ? "${disabled.config.programs.pi-coding-agent.configDir}/pi-blackhole/pi-blackhole-config.json"
      );
    assert !(disabled.config.xdg.configFile ? "mcp/mcp.json");
    assert
      !(
        disabled.config.home.file ? "${disabled.config.programs.pi-coding-agent.configDir}/optimizer.json"
      );
    assert !(disabled.config.home.sessionVariables ? C2C_BIN);
    assert !(disabled.config.home.sessionVariables ? PI_OFFLINE);
    assert !(disabled.config.home.sessionVariables ? PLAYWRIGHT_EXECUTABLE_PATH);
    assert
      !(disabled.config.home.file ? "${disabled.config.programs.pi-coding-agent.configDir}/skills");
    assert
      !(
        disabled.config.home.file
          ? "${disabled.config.programs.pi-coding-agent.configDir}/extensions/artifact-preview"
      );
    assert
      !(
        disabled.config.home.file
          ? "${disabled.config.programs.pi-coding-agent.configDir}/extensions/dev-journal"
      );
    assert
      !(disabled.config.home.file ? "${disabled.config.programs.pi-coding-agent.configDir}/prompts");
    assert
      !(
        disabled.config.home.file ? "${disabled.config.programs.pi-coding-agent.configDir}/templates/drain"
      );
    assert
      !(builtins.elem expectedCommandCodeProviderPath pluginsDisabled.config.programs.pi-coding-agent.settings.packages);
    assert
      !(builtins.elem expectedMcpAdapterPath pluginsDisabled.config.programs.pi-coding-agent.settings.packages);
    assert
      !(builtins.elem expectedPixOptimizerPath pluginsDisabled.config.programs.pi-coding-agent.settings.packages);
    assert
      !(builtins.elem expectedBlackholePath pluginsDisabled.config.programs.pi-coding-agent.settings.packages);
    assert
      builtins.length (
        builtins.filter (
          p: builtins.match ".*pi-sensitive-guard.*" p != null
        ) pluginsDisabled.config.programs.pi-coding-agent.settings.packages
      ) == 0;
    assert
      !(builtins.elem expectedHerdrAgentsPath pluginsDisabled.config.programs.pi-coding-agent.settings.packages);
    assert
      !(builtins.elem "${expectedPixToolsRoot}/pix-todo" pluginsDisabled.config.programs.pi-coding-agent.settings.packages);
    assert
      !(
        pluginsDisabled.config.home.file
          ? "${pluginsDisabled.config.programs.pi-coding-agent.configDir}/mcp-adapter.json"
      );
    assert
      !(
        pluginsDisabled.config.home.file
          ? "${pluginsDisabled.config.programs.pi-coding-agent.configDir}/optimizer.json"
      );
    assert !(pluginsDisabled.config.home.sessionVariables ? PLAYWRIGHT_EXECUTABLE_PATH);
    assert
      !(
        pluginsDisabled.config.home.file
          ? "${pluginsDisabled.config.programs.pi-coding-agent.configDir}/pi-blackhole/pi-blackhole-config.json"
      );
    assert
      !(
        pluginsDisabled.config.home.file
          ? "${pluginsDisabled.config.programs.pi-coding-agent.configDir}/agents/implementer.md"
      );
    assert overridden.config.programs.pi-coding-agent.package == overridePackage;
    assert builtins.elem overridePackage overridden.config.home.packages;
    assert settingsOverridden.config.programs.pi-coding-agent.settings.theme == "light";
    assert settingsOverridden.config.programs.pi-coding-agent.settings.retry.maxRetries == 3;
    assert default.config.programs.pi-coding-agent.settings.retry.provider.timeoutMs == 300000;
    assert
      settingsOverridden.config.programs.pi-coding-agent.settings.retry.provider.timeoutMs == 300000;
    assert
      settingsOverridden.config.programs.pi-coding-agent.settings.packages == [
        expectedCommandCodeProviderPath
        expectedEffortPath
        expectedTimestampsPath
        expectedPiHerdrPath
        expectedPixSudoPath
        expectedRpivAskUserPath
        expectedHerdrRenamePath
        expectedPiBgPath
        expectedVimModePath
        expectedUsagePath
        expectedMcpAdapterPath
        expectedBrowserGoblinPath
      ]
      ++ [
        expectedBlackholePath
        expectedPromptTemplateModelPath
        expectedPixTodoPath
        expectedRulesPath
        expectedWebAccessPath
        expectedHerdrAgentsPath
        expectedHcAgentsPath
        expectedVisionHandoffPath
        expectedSupiContextExtension
        expectedSupiExtrasPath
      ]
      ++ expectedPixToolPaths;
    assert
      settingsOverridden.config.programs.pi-coding-agent.keybindings == {
        "app.tools.expand" = "ctrl+e";
        "tui.editor.cursorLeft" = "left";
      };
    pkgs.runCommandLocal "pi-home-manager-module-evaluation" { nativeBuildInputs = [ pkgs.systemd ]; }
      ''
        unit=${localUpdaterSshUnit}
        git_ssh_command=${pkgs.lib.escapeShellArg localUpdaterGitSshCommand}
        git_ssh_wrapper="''${git_ssh_command#GIT_SSH_COMMAND=}"

        grep -Fx 'Environment=XDG_CACHE_HOME=/home/test/.local/state/pi-coding-agent-local-update/cache' "$unit"
        grep -Fx 'Environment=npm_config_cache=/home/test/.local/state/pi-coding-agent-local-update/cache/npm' "$unit"
        grep -Fx "Environment=$git_ssh_command" "$unit"
        test "$(grep -c '^Environment=GIT_SSH_COMMAND=' "$unit")" -eq 1
        case "$git_ssh_wrapper" in
          *[[:space:]]*)
            echo "GIT_SSH_COMMAND contains whitespace: $git_ssh_wrapper" >&2
            exit 1
            ;;
        esac

        runtime_dir="$TMPDIR/runtime"
        mkdir -m 0700 "$runtime_dir"
        XDG_RUNTIME_DIR="$runtime_dir" \
          systemd-analyze --user --recursive-errors=no verify "$unit" > verify.log 2>&1 || {
          cat verify.log >&2
          exit 1
        }
        if grep -F 'Invalid environment assignment' verify.log; then
          cat verify.log >&2
          exit 1
        fi

        test -x "$git_ssh_wrapper"
        grep -F -- '-F ' "$git_ssh_wrapper"
        grep -F -- ${pkgs.lib.escapeShellArg escapedLocalUpdaterSshConfigFile} "$git_ssh_wrapper"
        grep -F -- '-o BatchMode=yes' "$git_ssh_wrapper"

        touch $out
      '';

  artifact-preview =
    pkgs.runCommandLocal "pi-artifact-preview"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        test ! -e ${./config/extensions/artifact-preview}/node_modules
        node --experimental-strip-types ${./config/extensions/artifact-preview}/artifact-preview.self-check.ts
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${./config/extensions/artifact-preview}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  dev-journal =
    pkgs.runCommandLocal "pi-dev-journal"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        cp -R ${./config/extensions/dev-journal} dev-journal
        chmod -R u+w dev-journal
        mkdir -p dev-journal/node_modules/@earendil-works
        piRuntime=${expectedPackage}/lib/node_modules/pi-monorepo
        ln -s "$piRuntime" dev-journal/node_modules/@earendil-works/pi-coding-agent
        ln -s "$piRuntime/node_modules/@earendil-works/pi-ai" dev-journal/node_modules/@earendil-works/pi-ai
        ln -s "$piRuntime/node_modules/typebox" dev-journal/node_modules/typebox
        node --experimental-strip-types dev-journal/dev-journal.self-check.ts

        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${./config/extensions/dev-journal}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  lazy-tools =
    pkgs.runCommandLocal "pi-lazy-tools"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        cp -R ${./config/extensions/lazy-tools} lazy-tools
        chmod -R u+w lazy-tools
        mkdir -p lazy-tools/node_modules/@earendil-works
        piRuntime=${expectedPackage}/lib/node_modules/pi-monorepo
        ln -s "$piRuntime/node_modules/@earendil-works/pi-ai" lazy-tools/node_modules/@earendil-works/pi-ai
        ln -s "$piRuntime/node_modules/typebox" lazy-tools/node_modules/typebox
        node --experimental-strip-types lazy-tools/lazy-tools.self-check.ts

        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${./config/extensions/lazy-tools}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  env-loader =
    pkgs.runCommandLocal "pi-env-loader"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        cp -R ${./config/extensions/env-loader} env-loader
        chmod -R u+w env-loader
        node --experimental-strip-types env-loader/env-loader.self-check.ts

        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${./config/extensions/env-loader}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  project-mcp-json =
    pkgs.runCommandLocal "pi-project-mcp-json"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        cp -R ${./config/extensions/project-mcp-json} project-mcp-json
        chmod -R u+w project-mcp-json
        node --experimental-strip-types project-mcp-json/project-mcp-json.self-check.ts

        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${./config/extensions/project-mcp-json}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  glossary-loader =
    pkgs.runCommandLocal "pi-glossary-loader"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        cp -R ${./config/extensions/glossary-loader} glossary-loader
        chmod -R u+w glossary-loader
        node --experimental-strip-types glossary-loader/glossary-loader.self-check.ts

        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${./config/extensions/glossary-loader}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pi-idle-compact =
    pkgs.runCommandLocal "pi-idle-compact"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        cp -R ${./config/extensions/pi-idle-compact} pi-idle-compact
        chmod -R u+w pi-idle-compact
        node --experimental-strip-types pi-idle-compact/pi-idle-compact.self-check.ts

        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${./config/extensions/pi-idle-compact}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  # Real factory-load check: `pi --list-models` exits 0 without ever calling
  # -e factories or resolving their imports (verified empirically: a factory
  # that throws, or an import that does not exist, is silently swallowed), so
  # it cannot reject loader errors as CODING_STANDARDS.md requires. `pi ...
  # list` does invoke the factory and reports a synchronous throw before it
  # gets to "no credentials" -- the negative control below proves that this
  # grep still catches a broken factory before trusting a clean run of the
  # real one. Import-resolution errors ("Cannot find module") are instead
  # caught by the self-check's own plain `node` import of ./index.ts above.
  drain-watchdog =
    pkgs.runCommandLocal "pi-drain-watchdog"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
          pkgs.typescript
        ];
      }
      ''
        test ! -e ${./config/extensions/drain-watchdog}/node_modules
        cp -R ${./config/extensions/drain-watchdog} drain-watchdog
        chmod -R u+w drain-watchdog
        mkdir -p drain-watchdog/node_modules/@earendil-works
        piRuntime=${expectedPackage}/lib/node_modules/pi-monorepo
        ln -s "$piRuntime/node_modules/@earendil-works/pi-ai" drain-watchdog/node_modules/@earendil-works/pi-ai
        ln -s "$piRuntime/node_modules/@earendil-works/pi-tui" drain-watchdog/node_modules/@earendil-works/pi-tui
        ln -s "$piRuntime" drain-watchdog/node_modules/@earendil-works/pi-coding-agent
        # watchdog_* tool schemas (#31) use typebox directly, like dev-journal.
        ln -s "$piRuntime/node_modules/typebox" drain-watchdog/node_modules/typebox

        # M5(c): `node --experimental-strip-types` below only erases type annotations; it
        # never checks them, so a type error (wrong import, undeclared name, a
        # discriminated-union violation) is invisible to it. `tsc --noEmit` is the real
        # check; `bundler` resolution (not `nodenext`) avoids an unrelated pi-ai packaging
        # quirk (its emitted .d.ts files import JSON without the import-attribute syntax
        # NodeNext module resolution requires), and `--skipLibCheck` skips checking
        # dependencies' own .d.ts files, which is not this extension's problem to fix.
        tsc --noEmit --strict --skipLibCheck --allowImportingTsExtensions \
          --target es2022 --module esnext --moduleResolution bundler \
          drain-watchdog/index.ts drain-watchdog/drain-watchdog.self-check.ts
        node --experimental-strip-types drain-watchdog/drain-watchdog.self-check.ts

        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"

        cat > broken-extension.ts <<'JS'
        export default function broken() {
          throw new Error("checks.nix negative control: factory must fail loudly");
        }
        JS
        if pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ./broken-extension.ts list > broken.log 2>&1; then
          echo "negative control: a throwing factory did not make pi exit non-zero" >&2
          cat broken.log >&2
          exit 1
        fi
        grep -q 'Failed to load extension' broken.log || {
          echo "negative control: pi did not report the load failure; this check can no longer trust a clean run" >&2
          cat broken.log >&2
          exit 1
        }

        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e drain-watchdog/index.ts list > pi.log 2>&1 || true
        if grep -q 'Failed to load extension' pi.log; then
          echo "drain-watchdog extension failed to load:" >&2
          cat pi.log >&2
          exit 1
        fi
        touch $out
      '';

  bash-loop-guard =
    pkgs.runCommandLocal "pi-bash-loop-guard"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        cp -R ${./config/extensions/bash-loop-guard} bash-loop-guard
        chmod -R u+w bash-loop-guard
        node --experimental-strip-types bash-loop-guard/bash-loop-guard.self-check.ts

        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${./config/extensions/bash-loop-guard}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  dir-guard =
    pkgs.runCommandLocal "pi-dir-guard"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        cp -R ${./config/extensions/dir-guard} dir-guard
        chmod -R u+w dir-guard
        node --experimental-strip-types dir-guard/dir-guard.self-check.ts

        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${./config/extensions/dir-guard}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  no-until-loop =
    pkgs.runCommandLocal "pi-no-until-loop"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        cp -R ${./config/extensions/no-until-loop} no-until-loop
        chmod -R u+w no-until-loop
        node --experimental-strip-types no-until-loop/no-until-loop.self-check.ts

        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${./config/extensions/no-until-loop}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  formatting =
    pkgs.runCommandLocal "pi-home-manager-formatting"
      {
        nativeBuildInputs = [
          pkgs.nixfmt
          pkgs.jq
          pkgs.nodejs_22
          pkgs.gnutar
          pkgs.git
          pkgs.util-linux
        ];
      }
      ''
        nixfmt --check ${./flake.nix} ${./checks.nix} ${./modules/pi-coding-agent.nix} ${./modules/remote-pi-relay.nix} ${./modules/pi-coding-agent/agents.nix} ${./modules/pi-coding-agent/default-agents.nix} ${./modules/pi-coding-agent/pi-herdr-agents.nix} ${./packages/pi-diet-lsp.nix} ${./packages/pi-commandcode-provider.nix} ${./packages/pi-effort.nix} ${./packages/pi-timestamps.nix} ${./packages/pi-herdr.nix} ${./packages/pi-herdr-agents.nix} ${./packages/pi-hc-agents.nix} ${./packages/pi-herdr-sudo-task.nix} ${./packages/pi-herdr-rename.nix} ${./packages/pi-bg.nix} ${./packages/remote-pi-relay.nix} ${./packages/pi-vimmode.nix} ${./packages/pi-usage.nix} ${./packages/pi-mcp-adapter.nix} ${./packages/browser-goblin.nix} ${./packages/pix-optimizer.nix} ${./packages/pix-tools.nix} ${./packages/pix-sudo.nix} ${./packages/rpiv-ask-user-question.nix} ${./packages/pi-blackhole.nix} ${./packages/pi-sensitive-guard.nix} ${./packages/pi-prompt-template-model.nix} ${./packages/pi-rules.nix} ${./packages/pi-web-access.nix} ${./packages/pi-vision-handoff.nix} ${./packages/pi-vision-handoff-config-updater.nix} ${./packages/supi-context.nix} ${./packages/supi-extras.nix} ${./packages/toon.nix} ${./packages/pi-agent-rust.nix}
        WORKFLOW=${./.github/workflows/daily-update.yml} UPDATER=${./scripts/daily-update.sh} REGISTRY=${./pi-plugins.json} CHECKS=${./checks.nix} MISSING_INTEGRITY_FIXTURE=${./tests/fixtures/npm-lock-missing-integrity.json} CONTROL_RESOLVED_FIXTURE=${./tests/fixtures/npm-lock-control-resolved.json} bash ${./tests/daily-updater-self-check.sh}
        RUNNER=${./scripts/local-update.sh} PROMPT=${./scripts/local-update-recovery.md} bash ${./tests/local-updater-self-check.sh}
        touch $out
      '';

  diet-lsp-load =
    pkgs.runCommandLocal "pi-diet-lsp-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        test -f ${expectedDietLsp}/index.ts
        test ! -e ${expectedDietLsp}/node_modules
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedDietLsp} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  command-code-load =
    pkgs.runCommandLocal "pi-command-code-provider-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        export COMMANDCODE_MODELS_URL="http://127.0.0.1:1/models"
        export COMMANDCODE_MODELS_TIMEOUT_MS=1
        mkdir -p "$PI_CODING_AGENT_DIR"
        provider=${expectedCommandCodeProviderPath}
        test -f "$provider/package.json"
        test -f "$provider/index.ts"
        test ! -e "$provider/node_modules"
        grep -F '"name": "pi-commandcode-provider"' "$provider/package.json"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e "$provider" \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pi-effort-load =
    pkgs.runCommandLocal "pi-effort-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        effort=${expectedEffortPath}
        test -f "$effort/package.json"
        test -f "$effort/extensions/effort.ts"
        test ! -e "$effort/node_modules"
        grep -F '"name": "@nehlis/pi-effort"' "$effort/package.json"
        grep -F '"./extensions/effort.ts"' "$effort/package.json"
        grep -F 'pi.registerCommand("effort"' "$effort/extensions/effort.ts"
        grep -F 'pi.setThinkingLevel(requested)' "$effort/extensions/effort.ts"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e "$effort" \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pi-timestamps-load =
    pkgs.runCommandLocal "pi-timestamps-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        timestamps=${expectedTimestampsPath}
        test -f "$timestamps/package.json"
        test -f "$timestamps/extensions/timestamps.ts"
        test ! -e "$timestamps/node_modules"
        grep -F '"name": "pi-timestamps"' "$timestamps/package.json"
        grep -F 'pi.registerCommand("timestamps"' "$timestamps/extensions/timestamps.ts"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e "$timestamps" \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pi-herdr-load = pkgs.runCommandLocal "pi-herdr-load" { nativeBuildInputs = [ expectedPackage ]; } ''
    export HOME="$TMPDIR/home"
    export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
    export PI_TELEMETRY=0
    export HERDR_ENV=1
    export HERDR_PANE_ID=test-pane
    mkdir -p "$PI_CODING_AGENT_DIR"
    test -f ${expectedPiHerdrPath}/index.ts
    test ! -e ${expectedPiHerdrPath}/node_modules
    pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
      -e ${expectedPiHerdrPath} \
      --list-models > pi.log 2>&1
    ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
    touch $out
  '';

  pi-bg-load =
    pkgs.runCommandLocal "pi-bg-load"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        test -f ${expectedPiBgPath}/index.ts
        test ! -e ${expectedPiBgPath}/node_modules
        grep -F 'name: "agent_bg"' ${expectedPiBgPath}/src/tools/agent-bg.ts
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedPiBgPath} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pi-vimmode-load =
    pkgs.runCommandLocal "pi-vimmode-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        test -f ${expectedVimModePath}/index.js
        test -f ${expectedVimModePath}/config.d.ts
        test ! -e ${expectedVimModePath}/node_modules
        grep -F '"version": "0.9.0"' ${expectedVimModePath}/package.json
        grep -aF 'registerCommand(`vimmode`' ${expectedVimModePath}/index.js
        # pi-vimmode is a no-op in subagent children: insert mode would swallow the
        # first Escape that pi-herdr-agents' single-Escape interrupt relies on.
        grep -aF 'function Uh(e){if(process.env.PI_SUBAGENT_ID)return;Hh(e)}' ${expectedVimModePath}/index.js
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedVimModePath} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pi-usage-load =
    pkgs.runCommandLocal "pi-usage-load"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        usage=${expectedUsagePath}
        test -f "$usage/package.json"
        test -f "$usage/src/index.ts"
        test -d "$usage/node_modules/@narumitw/pi-tui-kit"
        grep -F '"name": "@narumitw/pi-usage"' "$usage/package.json"
        grep -F '"version": "${pluginLocks."pi-usage".version}"' "$usage/package.json"
        grep -F '"./dist/index.ts"' "$usage/package.json"
        grep -F 'pi.registerCommand("usage"' "$usage/dist/index.ts"

        # Load via the same jiti transform the pi extension loader uses; Node's
        # strip-only mode rejects upstream parameter properties (core.ts).
        cp -R "$usage/src" "$TMPDIR/usage-src"
        chmod -R u+w "$TMPDIR/usage-src"
        export PI_MONOREPO_PATH="${expectedPackage}/lib/node_modules/pi-monorepo"
        cd "$TMPDIR"
        node --input-type=module <<'EOF'
        import assert from "node:assert/strict";
        import { createRequire } from "node:module";
        import { pathToFileURL } from "node:url";
        const require = createRequire(
          pathToFileURL(process.env.PI_MONOREPO_PATH + "/package.json"),
        );
        const { createJiti } = require("jiti");
        const jiti = createJiti(process.cwd(), {
          moduleCache: false,
          tryNative: false,
          alias: {
            "@earendil-works/pi-coding-agent": process.env.PI_MONOREPO_PATH + "/dist/index.js",
            "@earendil-works/pi-ai":
              process.env.PI_MONOREPO_PATH + "/node_modules/@earendil-works/pi-ai/dist/compat.js",
            "@earendil-works/pi-tui":
              process.env.PI_MONOREPO_PATH + "/node_modules/@earendil-works/pi-tui/dist/index.js",
          },
        });
        const core = await jiti.import("./usage-src/core.ts", { default: true });
        const query = await jiti.import("./usage-src/query.ts", { default: true });
        const { redactUsageError } = core;
        const { queryProviderUsage, resolveUsageAuth, SUPPORTED_ADAPTERS } = query;

        const originalFetch = globalThis.fetch;
        const originalSetTimeout = globalThis.setTimeout;
        const originalClearTimeout = globalThis.clearTimeout;
        const model = (provider, baseUrl) => ({ id: "test", name: "Test", provider, baseUrl });
        const context = (current, auth) => ({
          model: current,
          modelRegistry: {
            getApiKeyAndHeaders: async () => ({ ok: true, apiKey: auth }),
            getProviderAuth: async () => ({ auth: { apiKey: auth, baseUrl: current.baseUrl } }),
            getAvailable: () => [current],
            getAll: () => [current],
          },
        });

        try {
          let calls = [];
          globalThis.fetch = async (url, options) => {
            calls.push({ url: String(url), headers: options.headers, signal: options.signal });
            if (String(url) === "https://openrouter.ai/api/v1/key") {
              return Response.json({ data: { usage: 1 } });
            }
            throw new Error("unexpected endpoint: " + url);
          };

          for (const [provider, origin, endpoint] of [
            ["openrouter", "https://openrouter.ai/api/v1", "https://openrouter.ai/api/v1/key"],
          ]) {
            const adapter = SUPPORTED_ADAPTERS.find((candidate) => candidate.id === provider);
            assert.ok(adapter);
            const auth = await resolveUsageAuth(context(model(provider, origin), "official-secret"), adapter);
            assert.ok(auth);
            await queryProviderUsage(adapter, auth, new AbortController().signal, 1_000);
            const call = calls.at(-1);
            assert.equal(call.url, endpoint);
            assert.deepEqual(call.headers, { Authorization: "Bearer official-secret", "User-Agent": "pi-usage" });
          }

          const callCount = calls.length;
          for (const [provider, origin] of [
            ["openrouter", "https://openrouter.example.test/api/v1"],
          ]) {
            const adapter = SUPPORTED_ADAPTERS.find((candidate) => candidate.id === provider);
            await assert.rejects(
              () => resolveUsageAuth(context(model(provider, origin), "custom-secret"), adapter),
              /custom.*base URL|official/iu,
            );
          }
          assert.equal(calls.length, callCount, "custom origins must not receive Authorization");

          const openrouter = SUPPORTED_ADAPTERS.find((candidate) => candidate.id === "openrouter");
          const auth = await resolveUsageAuth(
            context(model("openrouter", "https://openrouter.ai/api/v1"), "cap-secret"),
            openrouter,
          );
          globalThis.fetch = async () => new Response("x".repeat(70_000), { status: 200 });
          await assert.rejects(
            () => queryProviderUsage(openrouter, auth, new AbortController().signal, 1_000),
            /exceeded 65536 bytes/,
          );
          globalThis.fetch = async () => new Response("x".repeat(70_000), { status: 500 });
          await assert.rejects(
            () => queryProviderUsage(openrouter, auth, new AbortController().signal, 1_000),
            (error) => error instanceof Error && error.message.length < 5_000 && /returned 500/.test(error.message),
          );

          let timeoutDelay;
          globalThis.setTimeout = (callback, delay) => {
            timeoutDelay = delay;
            queueMicrotask(callback);
            return 1;
          };
          globalThis.clearTimeout = () => {};
          globalThis.fetch = (_url, options) => new Promise((_resolve, reject) => {
            options.signal.addEventListener("abort", () => reject(Object.assign(new Error("aborted"), { name: "AbortError" })), { once: true });
          });
          await assert.rejects(
            () => queryProviderUsage(openrouter, auth, new AbortController().signal, 15_000),
            /Timed out after 15s/,
          );
          assert.equal(timeoutDelay, 15_000);

          const redacted = redactUsageError(
            'Bearer bearer-token {"access_token":"access-token","refresh_token":"refresh-token","api_key":"api-token"} exact-secret header-secret',
            ["exact-secret", "header-secret"],
          );
          for (const secret of ["bearer-token", "access-token", "refresh-token", "api-token", "exact-secret", "header-secret"]) {
            assert.ok(!redacted.includes(secret));
          }
          assert.match(redacted, /<redacted>/);
        } finally {
          globalThis.fetch = originalFetch;
          globalThis.setTimeout = originalSetTimeout;
          globalThis.clearTimeout = originalClearTimeout;
        }
        EOF

        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e "$usage" \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pi-herdr-rename-load =
    pkgs.runCommandLocal "pi-herdr-rename-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        test -f ${expectedHerdrRenamePath}/src/index.ts
        test ! -e ${expectedHerdrRenamePath}/node_modules
        grep -F 'name: "rename_herdr_tab"' ${expectedHerdrRenamePath}/src/index.ts
        grep -F 'pi.exec("herdr", ["tab", "rename", tabId, name]' ${expectedHerdrRenamePath}/src/index.ts
        grep -F 'if (!hasHerdrEnvironment()) return;' ${expectedHerdrRenamePath}/src/index.ts
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedHerdrRenamePath} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  rpiv-ask-user-question-load =
    pkgs.runCommandLocal "pi-rpiv-ask-user-question"
      {
        nativeBuildInputs = [
          expectedPackage
          expectedRpivAskUser
        ];
      }
      ''
        # Registration contracts: rpiv's public event channels and the tool name.
        grep -F 'rpiv:ask-user:prompt' ${expectedRpivAskUserPath}/events.ts
        grep -F 'rpiv:ask-user:blocked' ${expectedRpivAskUserPath}/events.ts
        grep -F 'name: ASK_USER_QUESTION_TOOL_NAME' ${expectedRpivAskUserPath}/ask-user-question.ts
        grep -F 'ASK_USER_QUESTION_TOOL_NAME = "ask_user_question"' ${expectedRpivAskUserPath}/ask-user-question.ts
        grep -F 'export default function' ${expectedRpivAskUserPath}/index.ts

        # Blocked-event emission paths (wait + resolve).
        grep -F 'emitAskUserBlockedEvent(pi, true' ${expectedRpivAskUserPath}/ask-user-question.ts
        grep -F 'emitAskUserBlockedEvent(pi, false' ${expectedRpivAskUserPath}/ask-user-question.ts

        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedRpivAskUserPath}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  rpiv-herdr-bridge-load =
    pkgs.runCommandLocal "pi-rpiv-herdr-bridge" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        # Bridge contracts: rpiv event listeners forward to herdr:blocked.
        grep -F 'rpiv:ask-user:prompt' ${./config/extensions/rpiv-herdr-bridge/index.ts}
        grep -F 'rpiv:ask-user:blocked' ${./config/extensions/rpiv-herdr-bridge/index.ts}
        grep -F '"herdr:blocked", { active: false }' ${./config/extensions/rpiv-herdr-bridge/index.ts}
        grep -F '"herdr:blocked", { active: true, label' ${./config/extensions/rpiv-herdr-bridge/index.ts}
        grep -F 'pix:agent-state' ${./config/extensions/rpiv-herdr-bridge/index.ts}

        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${./config/extensions/rpiv-herdr-bridge}/index.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pi-herdr-sudo-task-load =
    pkgs.runCommandLocal "pi-herdr-sudo-task-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        export HERDR_ENV=1
        export HERDR_SOCKET_PATH="$TMPDIR/herdr.sock"
        export HERDR_PANE_ID=test-pane
        mkdir -p "$PI_CODING_AGENT_DIR"
        test -f ${expectedHerdrSudoTaskPath}/dist/index.js
        test ! -e ${expectedHerdrSudoTaskPath}/node_modules
        grep -F 'spawn("sudo",argv,{stdio:["inherit","pipe","pipe"]})' ${expectedHerdrSudoTaskPath}/dist/index.js
        grep -F 'if (!ctx.hasUI)' ${expectedHerdrSudoTaskPath}/dist/index.js
        grep -F 'Proceed with these exact commands? [y/n]:' ${expectedHerdrSudoTaskPath}/dist/index.js
        grep -F 'pi.events.emit("herdr:blocked", { active, label })' ${expectedHerdrSudoTaskPath}/dist/index.js
        grep -F 'setHerdrBlocked(pi, true, "Waiting for sudo approval")' ${expectedHerdrSudoTaskPath}/dist/index.js
        grep -F '() => setHerdrBlocked(pi, false)' ${expectedHerdrSudoTaskPath}/dist/index.js
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedHerdrSudoTaskPath} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  mcp-adapter-load =
    pkgs.runCommandLocal "pi-mcp-adapter-load"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.jq
        ];
      }
      ''
        mcp_config=${secretWrappedMcpConfig}
        jq -e '.mcpServers | has("open-design") | not' "$mcp_config"
        jq -e '.settings == {"idleTimeout":10,"projectServers":"allow","sampling":false}' "$mcp_config"
        # TUI patch applied: policy no longer gated on !interactive.
        grep -F '(loaded.projectServerPolicy === "allow")' ${expectedMcpAdapterPath}/project-server-trust.ts
        ! grep -F '!interactive && loaded.projectServerPolicy' ${expectedMcpAdapterPath}/project-server-trust.ts
        jq -e '.mcpServers.secret.env == {"PUBLIC":"visible"}' "$mcp_config"
        jq -e '.mcpServers.secret | has("args") | not' "$mcp_config"
        ! grep -F '/run/secrets/token' "$mcp_config"

        wrapper=$(jq -r '.mcpServers.secret.command' "$mcp_config")
        test -x "$wrapper"
        grep -F '/run/secrets/token' "$wrapper"
        grep -F 'export TOKEN' "$wrapper"
        grep -F '/bin/secret-mcp' "$wrapper"

        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        cp "$mcp_config" "$PI_CODING_AGENT_DIR/mcp-adapter.json"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedMcpAdapterPath} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  browser-goblin-load =
    pkgs.runCommandLocal "browser-goblin-load"
      {
        nativeBuildInputs = [
          expectedBrowserGoblin
          expectedPackage
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_BROWSER_ARTIFACT_DIR="$TMPDIR/artifacts"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"

        browser-goblin-agent-browser --version | grep -F ${pkgs.agent-browser.version}
        grep -F 'args.push("--session-name", session)' ${expectedBrowserGoblinPath}/extensions/pi-browser/index.ts
        grep -F '${expectedBrowserGoblin}/bin/browser-goblin-agent-browser' ${expectedBrowserGoblinPath}/extensions/pi-browser/index.ts

        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedBrowserGoblinPath} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pix-optimizer-load =
    pkgs.runCommandLocal "pix-optimizer-load"
      {
        nativeBuildInputs = [
          expectedPackage
          expectedToon
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        test -f ${expectedPixOptimizerPath}/src/index.ts
        test -f ${expectedPixOptimizerPath}/node_modules/@xynogen/pix-pretty/src/modal-frame.ts
        test ! -e ${expectedPixOptimizerPath}/node_modules/@xynogen/pix-pretty/node_modules
        test "$(toon --version)" = "2.3.0"
        printf '{"answer":42}\n' | toon | grep -Fx 'answer: 42'
        cat > "$PI_CODING_AGENT_DIR/settings.json" <<EOF
        {"packages":["${expectedPixOptimizerPath}"]}
        EOF
        pi --offline --no-prompt-templates --no-context-files \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        test ! -e "$PI_CODING_AGENT_DIR/optimizer.json"
        touch $out
      '';

  # Version-skew contract (see .pi/skills/pi-extension-version-skew): the load probe
  # does not initialize extensions — grep the sources for the contracts first.
  pix-sudo-load =
    pkgs.runCommandLocal "pix-sudo-load"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        test -f ${expectedPixSudoPath}/src/index.ts
        grep -F 'name: "sudo_run"' ${expectedPixSudoPath}/src/index.ts
        grep -F 'if (!ctx.hasUI)' ${expectedPixSudoPath}/src/index.ts
        grep -F 'spawnTool("sudo", ["-n", "true"]' ${expectedPixSudoPath}/src/lib.ts
        grep -F 'spawnTool("sudo", args, { stdio: ["pipe", "pipe", "pipe"] })' ${expectedPixSudoPath}/src/lib.ts
        # default export must be present (pi's loader requires a factory function;
        # named-only export = "Extension does not export a valid factory function").
        grep -F 'export default function' ${expectedPixSudoPath}/src/index.ts
        # root prompt must not auto-deny after 60 s (patched in packages/pix-sudo.nix).
        grep -F 'const ROOT_PROMPT_TIMEOUT_MS = Number(process.env.PIX_SUDO_PROMPT_TIMEOUT_MS ?? 0);' ${expectedPixSudoPath}/src/index.ts
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedPixSudoPath} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pix-tools-load =
    pkgs.runCommandLocal "pix-tools-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        test -f ${expectedPixPrettyPath}/src/index.ts
        test -d ${expectedPixTools}/lib/node_modules/pix-tools/node_modules/cli-highlight
        for tool in read write edit ls find grep; do
          test -f ${expectedPixToolsRoot}/pix-$tool/src/$tool.ts
          grep -F "name: \"$tool\"" ${expectedPixToolsRoot}/pix-$tool/src/$tool.ts
        done
        test -f ${expectedPixToolsRoot}/pix-data/src/index.ts
        grep -F 'void modelgrep.get()' ${expectedPixToolsRoot}/pix-data/src/index.ts
        test ! -e ${expectedPixToolsRoot}/pix-display
        test -f ${expectedPixToolsRoot}/pix-footer/src/extension.ts
        grep -F 'ctx.ui.setFooter' ${expectedPixToolsRoot}/pix-footer/src/footer.ts
        grep -zE 'import \{[^}]*(truncateToWidth|visibleWidth)[^}]*\} from "@earendil-works/pi-tui";' ${expectedPixToolsRoot}/pix-footer/src/footer.ts
        grep -F 'const line = [' ${expectedPixToolsRoot}/pix-footer/src/footer.ts
        grep -E '\[truncateToWidth\(line, width\)\]|visibleWidth\(line\) <= width' ${expectedPixToolsRoot}/pix-footer/src/footer.ts
        # pix-todo: default export factory + tool + collapse wiring (load probe
        # does not initialize extensions — grep contracts per version-skew skill).
        test -f ${expectedPixToolsRoot}/pix-todo/src/todo.ts
        grep -F 'name: "todo"' ${expectedPixToolsRoot}/pix-todo/src/todo.ts
        grep -F 'export default function' ${expectedPixToolsRoot}/pix-todo/src/todo.ts
        grep -F 'tickCollapse' ${expectedPixToolsRoot}/pix-todo/src/todo.ts
        grep -F 'appendEntry("todo-state")' ${expectedPixToolsRoot}/pix-todo/src/todo.ts
        cat > "$PI_CODING_AGENT_DIR/settings.json" <<'EOF'
        {"packages":${builtins.toJSON expectedPixAllToolPaths}}
        EOF
        pi --offline --no-prompt-templates --no-context-files \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pi-blackhole-load =
    pkgs.runCommandLocal "pi-blackhole-load"
      {
        nativeBuildInputs = [
          expectedPackage
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR/pi-blackhole"
        test -f ${expectedBlackholePath}/dist/index.js
        test ! -e ${expectedBlackholePath}/node_modules
        grep -F '"name": "pi-blackhole"' ${expectedBlackholePath}/package.json
        grep -F '"version": "${pluginLocks."pi-blackhole".version}"' ${expectedBlackholePath}/package.json
        # explicit config lands in the agent dir and carries pinned worker models
        install -m644 ${expectedBlackholeConfigFile} "$PI_CODING_AGENT_DIR/pi-blackhole/pi-blackhole-config.json"
        grep -F '"id": "personal/compactor"' "$PI_CODING_AGENT_DIR/pi-blackhole/pi-blackhole-config.json"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedBlackholePath} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pi-sensitive-guard-load =
    pkgs.runCommandLocal "pi-sensitive-guard-load"
      {
        nativeBuildInputs = [
          expectedPackage
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        guard=${expectedSensitiveGuardPath}
        test -f "$guard/index.ts"
        test -f "$guard/src/index.ts"
        test -d "$guard/node_modules/@aliou/sh"
        grep -F '"name": "pi-sensitive-guard"' "$guard/package.json"
        grep -F '"version": "${pluginLocks."pi-sensitive-guard".version}"' "$guard/package.json"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e "$guard" \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  pix-todo-load = pkgs.runCommandLocal "pix-todo-load" { nativeBuildInputs = [ expectedPackage ]; } ''
    export HOME="$TMPDIR/home"
    export XDG_CONFIG_HOME="$TMPDIR/config"
    export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
    export PI_TELEMETRY=0
    mkdir -p "$PI_CODING_AGENT_DIR"
    # Load probe does not initialize extensions — grep contracts first
    # (version-skew skill): factory export, tool name, collapse wiring.
    grep -F 'name: "todo"' ${expectedPixToolsRoot}/pix-todo/src/todo.ts
    grep -F 'export default function' ${expectedPixToolsRoot}/pix-todo/src/todo.ts
    grep -F 'tickCollapse' ${expectedPixToolsRoot}/pix-todo/src/todo.ts
    grep -F 'appendEntry("todo-state"' ${expectedPixToolsRoot}/pix-todo/src/todo.ts
    pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
      -e ${expectedPixToolsRoot}/pix-todo \
      --list-models > pi.log 2>&1
    ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
    touch $out
  '';

  rules-load = pkgs.runCommandLocal "pi-rules-load" { nativeBuildInputs = [ expectedPackage ]; } ''
    export HOME="$TMPDIR/home"
    export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
    export PI_TELEMETRY=0
    mkdir -p "$PI_CODING_AGENT_DIR"
    test -d ${expectedRulesPath}/node_modules/picomatch
    # Pi 1.0+ provides typebox through its loader; only real deps stay vendored.
    test ! -e ${expectedRulesPath}/node_modules/typebox
    test -d ${expectedRulesPath}/node_modules/yaml
    pi --offline --no-skills --no-prompt-templates --no-context-files \
      -e ${expectedRulesPath} \
      --list-models > pi.log 2>&1
    ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
    touch $out
  '';

  web-access-load =
    pkgs.runCommandLocal "pi-web-access-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        test -d ${expectedWebAccessPath}/node_modules/@mozilla/readability
        test -d ${expectedWebAccessPath}/node_modules/unpdf
        # Upstream moves the tool-name table between files across versions; check package sources, not one file.
        grep -qr --include='*.ts' --exclude-dir=node_modules 'webSearch: "web_search"' ${expectedWebAccessPath}
        grep -qr --include='*.ts' --exclude-dir=node_modules 'fetchContent: "fetch_content"' ${expectedWebAccessPath}
        grep -q 'name: toolNames.webSearch' ${expectedWebAccessPath}/index.ts
        grep -q 'name: toolNames.fetchContent' ${expectedWebAccessPath}/index.ts
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedWebAccessPath} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  vision-handoff-config-updater =
    pkgs.runCommandLocal "pi-vision-handoff-config-updater-check"
      {
        nativeBuildInputs = [
          expectedVisionHandoffConfigUpdater
          pkgs.jq
        ];
      }
      ''
        config="$TMPDIR/pi-vision-handoff.json"
        pi-vision-handoff-config-update "$config" zai/glm-5.3
        jq -e '. == {visionModel: "zai/glm-5.3", fallbackModels: []}' "$config" >/dev/null
        test "$(stat -c %a "$config")" = 600

        pi-vision-handoff-config-update "$config" zai/glm-5.3 cmd/deepseek ds
        jq -e '. == {visionModel: "zai/glm-5.3", fallbackModels: ["cmd/deepseek", "ds"]}' "$config" >/dev/null
        rm "$config"

        printf '%s\n' '{"enabled":false,"cacheMax":12,"visionModel":"old/model"}' > "$config"
        pi-vision-handoff-config-update "$config" google/gemini-2.5-pro
        jq -e '. == {enabled: false, cacheMax: 12, visionModel: "google/gemini-2.5-pro", fallbackModels: []}' "$config" >/dev/null

        printf '%s\n' 'not-json' > "$config"
        cp "$config" "$TMPDIR/before"
        if pi-vision-handoff-config-update "$config" openai/gpt-4o; then
          exit 1
        fi
        cmp "$TMPDIR/before" "$config"
        touch $out
      '';

  vision-handoff-load =
    pkgs.runCommandLocal "pi-vision-handoff-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        package=${expectedVisionHandoffPath}
        test -f "$package/package.json"
        test -f "$package/vision-handoff.ts"
        test ! -e "$package/node_modules"
        grep -F '"./vision-handoff.ts"' "$package/package.json"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e "$package" \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        test ! -e "$PI_CODING_AGENT_DIR/extensions/pi-vision-handoff.json"
        touch $out
      '';

  pi-hc-agents-load =
    pkgs.runCommandLocal "pi-hc-agents-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        hc=${expectedHcAgentsPath}
        test -f "$hc/extensions/index.ts"
        test -d "$hc/node_modules/@johnnywu/pi-agent-profiles"
        grep -F '"name": "@johnnywu/pi-herdr-agents"' "$hc/package.json"
        grep -F '"version": "${pluginLocks."pi-hc-agents".version}"' "$hc/package.json"
        for tool in hc_subagent hc_send hc_agents hc_renew hc_read hc_stop hc_rm hc_ls; do
          grep -rqF "name: '$tool'" "$hc/extensions"
        done
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e "$hc" \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  herdr-agents-load =
    pkgs.runCommandLocal "pi-herdr-agents-load"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.nodejs_22
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        export HERDR_ENV=1
        mkdir -p "$PI_CODING_AGENT_DIR"
        package=${expectedHerdrAgentsPath}
        entry="$package/pi-extension/subagents/index.ts"
        test -f "$entry"
        test -f "$package/README.md"
        test -f "$package/skills/pi-herdr-agents/SKILL.md"
        # Pi 1.0+ aliases @sinclair/typebox to its host copy; the package ships no vendored modules.
        test ! -e "$package/node_modules"
        grep -F 'name: "subagent",' "$package/pi-extension/subagents/launch-tools.ts"
        grep -F 'name: "subagent_resume",' "$package/pi-extension/subagents/launch-tools.ts"
        grep -F 'name: "subagent_send",' "$package/pi-extension/subagents/control-tools.ts"
        grep -F 'name: "subagent_stop",' "$package/pi-extension/subagents/control-tools.ts"
        grep -F 'name: "subagent_interrupt",' "$package/pi-extension/subagents/control-tools.ts"
        grep -F 'name: "subagent_cancel",' "$package/pi-extension/subagents/control-tools.ts"
        grep -F 'name: "subagents_list",' "$package/pi-extension/subagents/control-tools.ts"
        grep -F 'name: "subagents_write_task_models",' "$package/pi-extension/subagents/task-models.ts"
        grep -F 'name: "worktree_list",' "$package/pi-extension/subagents/worktree-tools.ts"
        grep -F 'name: "worktree_remove",' "$package/pi-extension/subagents/worktree-tools.ts"
        # Children rely on the launch passing `--tools`; lazy-tools never widens that set.
        grep -F '"--tools"' "$package/maestro/adapters/pi/launch.ts"
        # Child launches publish relay annotations (subagent/parent/name/role labels only, never task text) for peer disambiguation.
        grep -F 'PI_RELAY_ANNOTATIONS=' "$package/maestro/adapters/pi/launch.ts"
        grep -F 'subagent: "true"' "$package/maestro/adapters/pi/launch.ts"
        # A real child also learns its parent's Pi session id, so it can address the parent's relay `session` annotation; handoffs and resumes get neither.
        grep -F 'PI_SUBAGENT_PARENT_SESSION=' "$package/maestro/adapters/pi/launch.ts"
        grep -F 'function parentSessionAssignment(' "$package/maestro/adapters/pi/launch.ts"
        grep -F 'Never leave finished worktrees behind.' "$package/pi-extension/subagents/launch-tools.ts"
        cp -R "$package" "$TMPDIR/package"
        chmod -R u+w "$TMPDIR/package"
        mkdir -p "$TMPDIR/package/node_modules/@earendil-works" "$TMPDIR/package/node_modules/@sinclair"
        ln -s ${expectedPackage}/lib/node_modules/pi-monorepo \
          "$TMPDIR/package/node_modules/@earendil-works/pi-coding-agent"
        ln -s ${expectedPackage}/lib/node_modules/pi-monorepo/node_modules/@earendil-works/pi-ai \
          "$TMPDIR/package/node_modules/@earendil-works/pi-ai"
        ln -s ${expectedPackage}/lib/node_modules/pi-monorepo/node_modules/@earendil-works/pi-tui \
          "$TMPDIR/package/node_modules/@earendil-works/pi-tui"
        ln -s ${expectedPackage}/lib/node_modules/pi-monorepo/node_modules/typebox \
          "$TMPDIR/package/node_modules/typebox"
        ln -s ${expectedPackage}/lib/node_modules/pi-monorepo/node_modules/typebox \
          "$TMPDIR/package/node_modules/@sinclair/typebox"
        node --experimental-strip-types ${./tests/pi-herdr-agents-policy-self-check.mjs} \
          "$TMPDIR/package" "$TMPDIR/policy" ${managedImplementerFixture} ${managedStandardsReviewerFixture} \
          ${yamlSafeAgentFixture}
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e "$package" \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        touch $out
      '';

  supi-context-load =
    pkgs.runCommandLocal "supi-context-load" { nativeBuildInputs = [ expectedPackage ]; }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        test -d ${expectedSupiContextPath}/node_modules/@mrclrchtr/supi-core
        # Pi 1.0+ provides typebox through its loader; only supi-core stays vendored.
        test ! -e ${expectedSupiContextPath}/node_modules/typebox
        test -f ${expectedSupiContextPath}/src/extension.ts
        pi --offline --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedSupiContextPath}/src/extension.ts \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        test ! -e "$PI_CODING_AGENT_DIR/supi/config.json"
        touch $out
      '';

  supi-extras-load =
    pkgs.runCommandLocal "supi-extras-load"
      {
        nativeBuildInputs = [
          expectedPackage
          expectedOscclip
        ];
      }
      ''
        export HOME="$TMPDIR/home"
        export PI_CODING_AGENT_DIR="$HOME/.pi/agent"
        export PI_TELEMETRY=0
        mkdir -p "$PI_CODING_AGENT_DIR"
        test -d ${expectedSupiExtrasPath}/node_modules/@mrclrchtr/supi-core
        test ! -e ${expectedSupiExtrasPath}/node_modules/clipboardy
        grep -F 'spawn("osc-copy"' ${expectedSupiExtrasPath}/src/clipboard.ts
        ! grep -F 'import supiFooter' ${expectedSupiExtrasPath}/src/index.ts
        ! grep -F 'supiFooter(pi)' ${expectedSupiExtrasPath}/src/index.ts
        command -v osc-copy
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedSupiExtrasPath} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log
        test ! -e "$HOME/.pi/agent/supi/prompt-stash.json"
        touch $out
      '';

  prompt-templates =
    pkgs.runCommandLocal "pi-prompt-templates"
      {
        nativeBuildInputs = [
          expectedPackage
          pkgs.check-jsonschema
          pkgs.nodejs_22
          pkgs.yq-go
        ];
      }
      ''
        set -- ${./config/prompts}/*.md
        test "$#" -eq 11
        # Frontmatter must be valid YAML: an unquoted `key: value` inside description
        # makes the prompt-template plugin skip the whole template at runtime.
        for f in "$@"; do
          awk 'NR > 1 && /^---$/ { exit } NR > 1' "$f" > fm.yml
          yq '.' fm.yml > /dev/null
        done
        grep -F 'implementer: 10 minutes, standards: 10 minutes, spec: 15 minutes' ${./config/prompts}/executor.md
        grep -F 'repos/{owner}/{repo}/issues/<origin>/dependencies/blocked_by -F issue_id="$child_db"' \
          ${./config/prompts}/executor.md
        # #34 executor parallel topology: load-bearing invariants (each pin fails if its sentence is removed).
        grep -F 'Never derive the frontier from conversation memory' \
          ${./config/prompts}/executor.md
        grep -F 'gh api repos/{owner}/{repo}/issues/<target>/sub_issues --paginate' \
          ${./config/prompts}/executor.md
        grep -F '.issue_dependencies_summary.blocked_by==0 and ([.labels[].name]' \
          ${./config/prompts}/executor.md
        grep -F '(.assignees|length)==0 and .issue_dependencies_summary.blocked_by==0' \
          ${./config/prompts}/executor.md
        grep -F 'UNION the state-recorded SPLIT children UNION the state-recorded `SPLIT_WAITING` origins, each candidate re-verified live' \
          ${./config/prompts}/executor.md
        grep -F 'MINUS every ticket the state file already holds as claimed, live, or terminal' \
          ${./config/prompts}/executor.md
        grep -F 'and the exact `checkCommand` runs on the integration branch after every merge' \
          ${./config/prompts}/executor.md
        grep -F 'run the exact `checkCommand` in the integration worktree at the merge commit' \
          ${./config/prompts}/executor.md
        grep -F 'form a FIFO queue in `state.json`' \
          ${./config/prompts}/executor.md
        grep -F 'at most one merge in flight' \
          ${./config/prompts}/executor.md
        grep -F '— and `closingStepsDone` in `state.json` is false — perform the closing steps exactly once' \
          ${./config/prompts}/executor.md
        grep -F 'Persist `closingStepsDone: true`' \
          ${./config/prompts}/executor.md
        grep -F 'verify the checked-out branch is the integration branch and the pre-merge SHA is an ancestor of HEAD, then `git reset --hard <pre-merge-sha>`' \
          ${./config/prompts}/executor.md
        grep -F 'so the integration branch again equals `lastGreenIntegrationSha` and stays green' \
          ${./config/prompts}/executor.md
        grep -F 'Create the ticket worktree from `lastGreenIntegrationSha`' \
          ${./config/prompts}/executor.md
        grep -F 'updated only after a green post-merge check' \
          ${./config/prompts}/executor.md
        grep -F 'relaxes the single-writer-across-session rule of `/supervise` (which stays unchanged) to **one writer per worktree**' \
          ${./config/prompts}/executor.md
        grep -F 'every ticket passes its own standards review, executor-run check, and spec review before it may merge' \
          ${./config/prompts}/executor.md
        grep -F 'No end-of-run review of the integration branch exists' \
          ${./config/prompts}/executor.md
        grep -F 'No terminal leaves the ticket open, `ready-for-agent`, and assigned' \
          ${./config/prompts}/executor.md
        grep -F '/tmp/executor/<repo-slug>/<target>/state.json' \
          ${./config/prompts}/executor.md
        # #38: the LLM decides completion; the watchdog never reads executor state.
        # Each pin fails if its sentence is removed.
        grep -F 'the watchdog never reads your `state.json` and never completes the run by itself; you decide' \
          ${./config/prompts}/executor.md
        grep -F 'run the closing steps below, then call `watchdog_done` last' \
          ${./config/prompts}/executor.md
        grep -F 'completes the run as DONE at once' \
          ${./config/prompts}/executor.md
        grep -F 'treat that nudge as the same trigger, never as new work' \
          ${./config/prompts}/executor.md
        grep -F 'your own empty-frontier observation is the closing trigger' \
          ${./config/prompts}/executor.md
        # #38 negative pins: the closing-signal handshake is gone by design; a stale
        # sentence coming back (merge, revert, copy) would contradict the extension.
        for stale in 'the watchdog reads `closingStepsDone`' 'sends exactly one FINALIZING nudge' 'finalization not confirmed' 'with no leading or trailing dash'; do
          if grep -qF "$stale" ${./config/prompts}/executor.md; then
            echo "executor.md must not contain: $stale" >&2
            exit 1
          fi
        done
        if grep -qF 'hardcodes `hasClosingSteps: false`' ${./config/prompts}/executor.md; then
          echo 'executor.md must not contain: hardcodes `hasClosingSteps: false`' >&2
          exit 1
        fi
        if grep -qF 'so it never sends the FINALIZING closing nudge' ${./config/prompts}/executor.md; then
          echo 'executor.md must not contain: so it never sends the FINALIZING closing nudge' >&2
          exit 1
        fi
        if grep -qF 'is the sole closing trigger' ${./config/prompts}/executor.md; then
          echo 'executor.md must not contain: is the sole closing trigger' >&2
          exit 1
        fi
        if grep -qF 'revisit this section when `hasClosingSteps` is wired' ${./config/prompts}/executor.md; then
          echo 'executor.md must not contain: revisit this section when `hasClosingSteps` is wired' >&2
          exit 1
        fi
        grep -F '`watchdog_stop` only pauses a run and is never used to complete one' \
          ${./config/prompts}/executor.md
        grep -F 'completion is `watchdog_done`' ${./config/prompts}/executor.md
        grep -F 'non-agent = a blocker lacking `ready-for-agent`' \
          ${./config/prompts}/executor.md
        grep -F 'issues/<n>/dependencies/blocked_by --jq' \
          ${./config/prompts}/executor.md
        grep -F 'Children never survive session death' \
          ${./config/prompts}/executor.md
        grep -F 'ends with exactly one verdict line: `MERGED <merge-commit-sha>`, `RESET <pre-merge-sha>`' \
          ${./config/prompts}/executor.md
        grep -F 'repair from a temporary worktree at `lastGreenIntegrationSha`' \
          ${./config/prompts}/executor.md
        grep -F 'This executor treats an implementer `FAIL` as one failed pass' \
          ${./config/prompts}/executor.md
        grep -F 'Parallel width: `PARALLEL_WIDTH` tickets' \
          ${./config/prompts}/executor.md
        grep -F 'gh pr list --head integration/<slug>' \
          ${./config/prompts}/executor.md
        grep -F 'commit-or-discard' \
          ${./config/prompts}/executor.md
        grep -F '.[] | select(.state=="open" and (.assignees|length)==0 and .issue_dependencies_summary.blocked_by==0 and ([.labels[].name]' \
          ${./config/prompts}/executor.md
        grep -F 'issues/<n> --jq '"'"'select(.state=="open" and (.assignees|length)==0 and .issue_dependencies_summary.blocked_by==0 and ([.labels[].name]' \
          ${./config/prompts}/executor.md
        grep -F '(it equals `lastGreenIntegrationSha`; if it does not, apply the resume reconciliation first)' \
          ${./config/prompts}/executor.md
        grep -F '`PASSED` closes the ticket with the evidence comment; `FAILED` and `ESCALATED` relabel it `ready-for-human`' \
          ${./config/prompts}/executor.md
        grep -F 'gh issue edit <n> --remove-label ready-for-agent --add-label <label> --remove-assignee @me' \
          ${./config/prompts}/executor.md
        grep -F '`needs-info` only when information is missing from the human' \
          ${./config/prompts}/executor.md
        grep -F 'malformed, missing, or `HANDOVER` merger verdict' \
          ${./config/prompts}/executor.md
        grep -F 'A second bad verdict of any of those three classes (`CONFLICT`, malformed or missing, `HANDOVER`)' \
          ${./config/prompts}/executor.md
        grep -F 'Never a third merger run for one merge attempt and never a stalled queue' \
          ${./config/prompts}/executor.md
        grep -F 'git merge --no-ff --no-edit <ticket-branch>' \
          ${./config/prompts}/executor.md
        grep -F 'git merge --no-ff --no-edit <lastGreenIntegrationSha>' \
          ${./config/prompts}/executor.md
        grep -F 'UNION the state-recorded `SPLIT_WAITING` origins' \
          ${./config/prompts}/executor.md
        grep -F 'A `SPLIT_WAITING` origin is never removed before its per-id check' \
          ${./config/prompts}/executor.md
        grep -F 'spawn a fresh implementer in the kept worktree and branch it already owns' \
          ${./config/prompts}/executor.md
        grep -F 'so it keeps the set non-empty until respawned and terminal' \
          ${./config/prompts}/executor.md
        grep -F 'verify the recorded run no longer writes' \
          ${./config/prompts}/executor.md
        grep -F 'goes back to the head of the merge queue (`MERGE_QUEUED`) for a fresh merger with no failed-pass charge' \
          ${./config/prompts}/executor.md
        grep -F 'never adopt it unchecked' \
          ${./config/prompts}/executor.md
        grep -F '(iii) remove the integration worktree last' \
          ${./config/prompts}/executor.md
        grep -F 'git -C <integration-worktree> branch -d <branch>' \
          ${./config/prompts}/executor.md
        grep -F 'from an explicit start point, never from whatever is checked out' \
          ${./config/prompts}/executor.md
        grep -F 'origin/<default-branch>` (the local `<default-branch>` tip when no remote exists)' \
          ${./config/prompts}/executor.md
        grep -F '.[] | select(.state=="open" and (.assignees|length)==0 and .issue_dependencies_summary.blocked_by==0 and ([.labels[].name] | (index("ready-for-agent") != null and index("needs-info") == null and index("ready-for-human") == null and index("wontfix") == null))) | .number' \
          ${./config/prompts}/executor.md
        grep -F 'issues/<n> --jq '"'"'select(.state=="open" and (.assignees|length)==0 and .issue_dependencies_summary.blocked_by==0 and ([.labels[].name] | (index("ready-for-agent") != null and index("needs-info") == null and index("ready-for-human") == null and index("wontfix") == null))) | .number' \
          ${./config/prompts}/executor.md
        grep -F 'pickable predicate: open, `ready-for-agent`, no assignee, none of `needs-info` / `ready-for-human` / `wontfix`, no open native blockers.' \
          ${./config/prompts}/executor.md
        grep -F 'git branch --no-track integration/<slug> origin/<default-branch>' \
          ${./config/prompts}/executor.md
        grep -F '`--no-track` on `git branch` is mandatory' \
          ${./config/prompts}/executor.md
        grep -F 'git worktree add /tmp/executor/<repo-slug>/<target>/integration integration/<slug>' \
          ${./config/prompts}/executor.md
        grep -F 'never rename it later' \
          ${./config/prompts}/executor.md
        if grep -qF 'executor/<target>-integration' ${./config/prompts}/executor.md; then exit 1; fi
        grep -F 'gh repo view --json defaultBranchRef --jq .defaultBranchRef.name' \
          ${./config/prompts}/executor.md
        grep -F 'git -C <integration-worktree> push -u origin integration/<slug>:integration/<slug>' \
          ${./config/prompts}/executor.md
        grep -F 'gh pr create --base <default-branch> --head integration/<slug>' \
          ${./config/prompts}/executor.md
        grep -F 'The executor never pushes to `<default-branch>` and never runs a bare `git push`' \
          ${./config/prompts}/executor.md
        grep -F 'an implementer or reviewer malformed or missing verdict (a merger'"'"'s is recoverable under merge loop step 4, never a terminal by itself)' \
          ${./config/prompts}/executor.md
        grep -F 'then exactly one counted fix-loop pass for that ticket' \
          ${./config/prompts}/executor.md
        grep -F 'Merger `BLOCKED` → guarded reset, ticket `BLOCKED`' \
          ${./config/prompts}/executor.md
        grep -F '`ready-for-human` whenever a human action or decision is required (low-tolerance handoff, split-depth cap, no strictly smaller scope, merger `BLOCKED`, an implementer or reviewer malformed or missing verdict, any other implementer `BLOCKED`)' \
          ${./config/prompts}/executor.md
        grep -F 'a `SPLIT_WAITING` origin whose SPLIT child has closed is a candidate' \
          ${./config/prompts}/executor.md
        if grep -qF 'against main' ${./config/prompts}/executor.md; then
          echo 'executor.md must not contain: against main' >&2
          exit 1
        fi
        if grep -qF 'push the integration branch' ${./config/prompts}/executor.md; then
          echo 'executor.md must not contain: push the integration branch' >&2
          exit 1
        fi
        # Negative pins (explicit if/exit: a bare `! grep` never trips errexit): wrong width values and the check-skip regression must never appear.
        if grep -qF 'PARALLEL_WIDTH = 30' ${./config/prompts}/executor.md; then
          echo 'executor.md must not contain: PARALLEL_WIDTH = 30' >&2
          exit 1
        fi
        if grep -qF 'check: skipped' ${./config/prompts}/executor.md; then
          echo 'executor.md must not contain: check: skipped' >&2
          exit 1
        fi
        ! grep -RE '^(model|thinking|chain|loop|subagent|deterministic):' ${./config/prompts}
        test "$(grep -RE '^skill: writing-for-agents$' ${./config/prompts} | wc -l)" -eq 1
        test ! -e ${./config/prompts}/setup-drain-agents.md
        grep -F 'do not load `~/.pi/agent/templates/drain/AGENTS.md` unless' \
          ${./config/prompts}/drain-wizard.md
        grep -F 'load_tools({ group: "subagents" })' ${./config/prompts}/drain-wizard.md
        grep -F '## Conditional materialization procedure' ${./config/templates/drain/AGENTS.md}
        grep -F 'continuous-bounded-rounds' ${./config/templates/drain/DRAIN-PROMPT.template.md}
        grep -F 'load_tools({ group: "subagents" })' ${./config/templates/drain/DRAIN-PROMPT.template.md}
        grep -F 'Main owns the delivery state machine' ${./config/templates/drain/DRAIN-PROMPT.template.md}
        grep -F 'Context compaction may occur at any child settlement boundary.' ${./config/templates/drain/DRAIN-PROMPT.template.md}
        ! grep -R -F 'delivery-orchestrator' ${./config/prompts}/drain-wizard.md ${./config/templates/drain}
        test "$(grep -c '^| `.*` |' ${./config/templates/drain/AGENTS.md})" -eq 7
        grep -F 'Notification failure is audited' ${./config/templates/drain/REFERENCE.md}
        test ! -e ${./config/skills}/grilling
        grep -F '**Small or short-lived app:** useful logs are enough.' \
          ${./config/skills}/telemetry-planning/SKILL.md
        grep -F '**Daemon or long-running app:** consider OpenTelemetry.' \
          ${./config/skills}/telemetry-planning/SKILL.md
        ! grep -F 'Stop asking questions when we reach a shared understanding and big decision was already made, because relatively smaller decisions would automatically derive.' \
          ${default.config.programs.pi-coding-agent.skills.grilling}/SKILL.md

        check-jsonschema --check-metaschema \
          ${./config/templates/drain/contract.schema.json} \
          ${./config/templates/drain/state-event.schema.json}
        check-jsonschema \
          --schemafile ${./config/templates/drain/contract.schema.json} \
          ${./config/templates/drain/contract.template.json}
        node -e '
          const fs = require("fs");
          const contract = JSON.parse(fs.readFileSync(process.argv[1]));
          if (contract.review.deliveryLoopBudget !== 10) throw new Error("delivery loop budget must be 10");
          if ("quickBudget" in contract.review || "deepBudget" in contract.review) throw new Error("separate reviewer budgets remain");
          contract.housekeeping.notifications = {
            notifierRef: "existing-notifier",
            destinationRef: "ops-channel",
            remindAfterSeconds: 7200,
            repeatEverySeconds: 86400,
            statuses: ["merge-request-open", "build-running"]
          };
          fs.writeFileSync(process.argv[2], JSON.stringify(contract));
        ' ${./config/templates/drain/contract.template.json} "$TMPDIR/notified-contract.json"
        check-jsonschema \
          --schemafile ${./config/templates/drain/contract.schema.json} \
          "$TMPDIR/notified-contract.json"
        cat > "$TMPDIR/state-event.json" <<'EOF'
        {
          "version": 1,
          "eventId": "event-0001",
          "previousEventId": null,
          "sequence": 1,
          "generation": 1,
          "ticket": "T-1",
          "owner": "pi-drain:test",
          "contractHash": "0000000000000000000000000000000000000000000000000000000000000000",
          "policyTier": "policies",
          "policy": "standard",
          "phase": "quick-review",
          "branch": "drain/T-1",
          "revision": "deadbeef",
          "activeChild": {
            "role": "quick-reviewer",
            "label": "T-1 quick 1",
            "paneId": "pane-1",
            "tabId": "tab-1"
          },
          "buildAttempts": 1,
          "quickAttempts": 1,
          "deepAttempts": 0,
          "deployFixAttempts": 0,
          "mrRef": null,
          "deploymentRef": null,
          "reportRefs": [],
          "outcome": null,
          "createdAt": "2026-08-20T00:00:00Z"
        }
        EOF
        check-jsonschema \
          --schemafile ${./config/templates/drain/state-event.schema.json} \
          "$TMPDIR/state-event.json"
        export HOME="$TMPDIR/home"
        export PI_TELEMETRY=0
        mkdir -p "$HOME"
        pi --offline --no-extensions --no-skills --no-prompt-templates --no-context-files \
          -e ${expectedPromptTemplateModelPath} \
          --skill ${expectedWritingForAgents} \
          --prompt-template ${./config/prompts} \
          --list-models > pi.log 2>&1
        ! grep -E 'Extension issues|Failed to load extension|Cannot find module|Error:' pi.log

        touch $out
      '';
}
