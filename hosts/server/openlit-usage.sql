-- One row for each answer of a model. Each agent says it in its own way.
-- tokens_in has the cached ones in it. Codex sends no cost.
CREATE OR REPLACE VIEW orbs_usage AS
SELECT
    toDateTime(Timestamp) AS time, 'Claude Code' AS agent,
    ResourceAttributes['orb.name'] AS orb, ResourceAttributes['orb.host'] AS host,
    LogAttributes['model'] AS model,
    toUInt64OrZero(LogAttributes['input_tokens']) + toUInt64OrZero(LogAttributes['cache_read_tokens'])
        + toUInt64OrZero(LogAttributes['cache_creation_tokens']) AS tokens_in,
    toUInt64OrZero(LogAttributes['output_tokens']) AS tokens_out,
    toFloat64OrZero(LogAttributes['cost_usd']) AS cost
FROM otel_logs
WHERE ServiceName = 'claude-code' AND Body = 'claude_code.api_request'
UNION ALL
SELECT
    toDateTime(Timestamp), if(ServiceName = 'opencode', 'OpenCode', 'Codex'),
    ResourceAttributes['orb.name'], ResourceAttributes['orb.host'],
    coalesce(nullIf(SpanAttributes['gen_ai.request.model'], ''), nullIf(turns.model, ''), 'unknown'),
    toUInt64OrZero(SpanAttributes['gen_ai.usage.input_tokens']),
    toUInt64OrZero(SpanAttributes['gen_ai.usage.output_tokens']),
    toFloat64OrZero(SpanAttributes['opencode.usage.cost_usd'])
FROM otel_traces
LEFT JOIN ( -- Codex says the model on the turn that the answer belongs to
    SELECT TraceId, any(SpanAttributes['model']) AS model
    FROM otel_traces WHERE ServiceName LIKE 'codex%' AND SpanName = 'session_task.turn' GROUP BY TraceId
) AS turns USING TraceId
WHERE (ServiceName = 'opencode' AND SpanName = 'SessionStep.attempt')
   OR (ServiceName LIKE 'codex%' AND SpanName = 'handle_responses' AND mapContains(SpanAttributes, 'gen_ai.usage.input_tokens'));
