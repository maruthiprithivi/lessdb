# LessDB physical-AI envelope adapter

[`tools/physical_ai_adapter.py`](../tools/physical_ai_adapter.py) is an offline, simulator-neutral adapter. It accepts bounded simulator events and emits `lessdb-physical-envelope/v1` records. Supported profiles: `reachy-mini`, `reachy-2`, and `microduck`. No simulator or robot connection is needed.

From the repository root:

```sh
${LESSVILLE_PYTHON:-python3} tools/physical_ai_adapter.py --profile reachy-mini --example
${LESSVILLE_PYTHON:-python3} tools/physical_ai_adapter.py --profile microduck \
  < simulator-events.jsonl > lessdb-envelopes.jsonl
```

An event supplies an episode, simulator time, device sequence, sensor and event kind. The adapter can carry frame-aware pose, uncertainty, calibration and evidence references. Observation IDs are stable across replay. An optional action proposal is **draft-only**, with a freshness bound and idempotency key. The adapter does not authorize or execute it. The application owns policy, execution and reconciliation; the adapter is not a controller or a safety interlock.

Run the [adapter unit test](../tools/test_physical_ai_adapter.py) using the command in [developer commands](DEV-COMMANDS.md#physical-envelope-adapter).

**Retired from Lessville:** The MuJoCo/browser viewing, capture and experiment tools were retired in slice 2. See [Retired in slice 2](RETIRED-IN-SLICE2.md).
