# SwiftAssist Agent Benchmarks

SwiftAssist evaluates agent assistance with matched pairs, not anecdotal token
counts. A pair must use the same task, source snapshot, model, reasoning setting,
and starting working-tree state. One run is unassisted; the other may use
`swiftassist inspect` and `swiftassist transform`.

Store each run as JSON using schema 1 and retain the prompts, command events,
reports, plan/proof bundles, and final diff beside it:

```json
{
  "schema": 1,
  "format": "swiftassist-agent-benchmark-run",
  "pairID": "property-impact-001",
  "taskID": "property-impact",
  "method": "baseline",
  "sourceSnapshotSHA256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  "model": "recorded-model-id",
  "reasoningSetting": "high",
  "metrics": {
    "uncachedInputTokens": 10000,
    "cachedInputTokens": 2000,
    "outputTokens": 1000,
    "reasoningTokens": 3000,
    "agentTurns": 8,
    "toolCalls": 24,
    "agentVisibleSourceBytes": 180000,
    "filesOpened": 28,
    "compileAttempts": 5,
    "compileRepairTurns": 4,
    "elapsedValidationMilliseconds": 90000,
    "acceptedChangedLines": 80,
    "reviewCorrections": 1,
    "laterDefects": 0
  }
}
```

The assisted record uses the same `pairID` and identity fields with method
`swiftassist`. Compare the pair with the executable gate:

```bash
swiftassist benchmark compare baseline.json assisted.json --format agent
```

The default first-release thresholds are 30% fewer agent-visible source bytes,
25% fewer total model tokens, 50% fewer compile-repair turns when the baseline
has repair turns, and no review-correction or later-defect regression. The
proposal's stricter 50% token target for supported propagation fixtures can be
enforced with `--minimum-token-reduction 50`.

Recommended task IDs cover property impact, enum propagation, protocol/test
double changes, actor-backed repositories, dependency registration,
representation propagation, App Intents, source-family recomposition, and
suite-wide API migration. Results should be reviewed blind to the method where
practical.
