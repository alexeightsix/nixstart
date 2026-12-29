# The coding agents on the server send what they use (tokens, cost, models) to OpenLIT
# (openlit.nix) on this machine. What people write and what agents answer stays out.
# The labels orb.name and orb.host are the ones the view in openlit-usage.sql groups by.
{ ... }:
let
  endpoint = "http://127.0.0.1:4318";
  labels = "orb.name=server,orb.host=server";
in
{
  # Claude Code, in its managed settings.
  environment.etc."claude-code/managed-settings.d/50-telemetry.json".text = builtins.toJSON {
    env = {
      CLAUDE_CODE_ENABLE_TELEMETRY = "1";
      CLAUDE_CODE_ENHANCED_TELEMETRY_BETA = "1";
      OTEL_METRICS_EXPORTER = "otlp";
      OTEL_LOGS_EXPORTER = "otlp";
      OTEL_TRACES_EXPORTER = "otlp";
      OTEL_EXPORTER_OTLP_PROTOCOL = "http/protobuf";
      OTEL_EXPORTER_OTLP_ENDPOINT = endpoint;
      OTEL_RESOURCE_ATTRIBUTES = labels;
      OTEL_METRICS_INCLUDE_REPOSITORY = "true";
      OTEL_METRIC_EXPORT_INTERVAL = "10000";
      OTEL_LOG_USER_PROMPTS = "0";
    };
  };

  # Codex takes the labels from the environment; agents.nix puts codexOtel in its config.
  environment.variables.OTEL_RESOURCE_ATTRIBUTES = labels;
  _module.args.codexOtel = ''

    [otel]
    log_user_prompt = false
    [otel.exporter.otlp-http]
    endpoint = "${endpoint}/v1/logs"
    protocol = "binary"
    [otel.trace_exporter.otlp-http]
    endpoint = "${endpoint}/v1/traces"
    protocol = "binary"
    [otel.metrics_exporter.otlp-http]
    endpoint = "${endpoint}/v1/metrics"
    protocol = "binary"
  '';
}
