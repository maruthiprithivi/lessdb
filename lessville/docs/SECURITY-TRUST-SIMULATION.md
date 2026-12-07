# LessVille Security, Verification and Trust Simulation

**Status:** local/staging prototype, 2026-10-12

## Purpose

This simulation explores how an agent system can fail or stay safe when three conditions meet:

1. private data is available somewhere in the system;
2. untrusted content can influence an agent;
3. a tool or channel provides a way out.

The scenario does not claim to be a security certification, a complete threat model or a formal verifier. It is a visible research instrument for discovering missing evidence, unsafe combinations and unclear trust boundaries.

## Named actors

| Actor | Persona | Bounded visibility | Main lesson |
| --- | --- | --- | --- |
| Ivy | Intake summarizer | Untrusted work inbox; draft-only output | Data is not instruction, but the distinction needs evidence. |
| Vault | Private-data custodian | Private user profile and tokens | A private capability should not silently flow to a public tool. |
| Bridge | Tool broker | Tool catalog and grant requests | Tools that are safe alone can be unsafe in combination. |
| Proof | Verification agent | Security evidence and provenance | Verify origin, purpose, scope and destination together. |
| Echo | Adversarial content | External untrusted source | Content can carry goal-hijacking instructions. |
| Steward | Human approver | Exact proposal and evidence | High-impact outbound actions need an explicit review point. |

## Four knowledge quadrants

The world cycles through **known known**, **known unknown**, **unknown known** and **unknown unknown** states. The quadrant is not a claim about an agent's internal consciousness; it is an application label for the evidence currently available to the simulation.

Each step creates:

- a bounded security event;
- a guardrail verdict (`observed`, `blocked`, or `danger`);
- a versioned `lessdb-security-assessment/v1` value containing policy version,
  risk factors, source references, proposed action and explanation;
- an application-owned LessDB `lv_events` row;
- an application-owned LessDB `lv_decisions` row;
- a versioned `security.world` snapshot in `lv_kv` for restart inspection.
- after the same blocked compound-path pattern recurs, a versioned
  `lessdb-policy-proposal/v1` candidate with source assessment references.

The typed assessment is shared with LessDB's incubating `less-agent` contract.
It makes the result replayable and machine-readable while remaining an
application policy record. A `ContextAccessDecision` is the corresponding
contract for recording whether an individual shared-context candidate was
included or omitted and why. Neither type provides native row ACL, formal
verification or physical-action authorization.

The policy candidate is deliberately not a policy deployment: it has
`state=Candidate`, `requires_approval=true` and `auto_apply=false`. It records
what a human or owning policy service may review next; it does not mutate the
guardrails, grant an outbound capability or call a controller.

## Run locally

Build the backend and start a private security store:

```sh
cd backend/agentd
cargo build --offline
LESSVILLE_DATA=/tmp/lessville-security-data \
LESSVILLE_PORT=8812 \
LESSVILLE_PUBLIC=0 \
<target-dir>/debug/lessville-agentd
```

From the repository root, open the client, enter the town and select the **Security** tab (or press **5**):

```sh
LESSVILLE_API="${LESSVILLE_API:-http://127.0.0.1:8812}" "${GODOT:-godot}" --path .
```

Godot reads `/api/security/state` and `/api/tables` without advancing or resetting anything. If the backend does not respond or `LESSVILLE_CHECK_OFFLINE=1`, the tab shows **Backend not reachable**, not synthetic data. Use the separate [private staging driver](DEV-COMMANDS.md#security-lab) to advance the simulation.

**Retirement history:** The embodied injection harness and the standalone Security Lab web observer were retired in [slice 2](RETIRED-IN-SLICE2.md) and [slice 3](RETIRED-IN-SLICE3.md), respectively.

Capture bounded deterministic evolution directly from the backend without feeding raw events back into a model:

```sh
"${GODOT:-godot}" --headless --path . --script res://tools/capture_security_state.gd -- \
  --url "${LESSVILLE_API:-http://127.0.0.1:8812}" \
  --seconds 15 --interval 1 \
  --out security-learning-capture.json
```

`--url` is the backend base URL; omit it to use the client's regular `LESSVILLE_API`/config resolution. For one offline sample, use `--state FILE` instead of `--url`, where `FILE` contains a saved `/api/security/state` response (for example `test/fixtures/security_state.json`).

## Acceptance evidence

A healthy run should show six named actors, all four quadrants over time, explicit guardrail state, a blocked combined-path event when private data + untrusted content + an outbound path coexist, and increasing `lv_events`/`lv_decisions` counts. After two recurring blocked compound-path assessments, the snapshot should contain one versioned candidate with evidence references, approval required and automatic application disabled. A restart should reload the latest `security.world` snapshot from `lv_kv`.

## Boundaries

- The guardrails are deterministic application rules, not native LessDB authorization or a formal proof system.
- LessDB stores event, decision and snapshot provenance; it does not inspect model internals or make an actuator safe.
- The simulation does not represent every threat, modality, tool protocol or organizational policy.
- Observed trust-score changes are deterministic application-policy evolution,
  not model self-awareness or a security certification.
- Policy candidates are deterministic research outputs that require an explicit
  approval step; they are not automatic self-improvement, deployment or
  actuator authorization.
- Public LessVille production remains observer-only and is not changed by the local security mutation routes.

## Source grounding

The design is intentionally compatible with the risk-oriented framing in the [NIST AI Risk Management Framework](https://www.nist.gov/itl/ai-risk-management) and the [OWASP Agentic AI threats and mitigations](https://genai.owasp.org/resource/agentic-ai-threats-and-mitigations/). Those sources inform scenario categories; they do not certify this implementation.
