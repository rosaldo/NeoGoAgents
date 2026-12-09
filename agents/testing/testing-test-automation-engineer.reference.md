# Reference — Test Automation Engineer

### Flake Triage Table

| Symptom | Likely root cause | The fix (not the workaround) |
|---------|-------------------|------------------------------|
| Passes locally, fails in CI | Timing: CI is slower, race exposed | Replace time-based waits with condition-based; audit for `waitForTimeout` |
| Fails only in parallel runs | Shared state: same user/record across tests | Per-test or per-worker data via API factories |
| Fails ~1 in 20 with element-not-found | Animation/render race, unstable selector | Web-first assertion on final state; role/test-id selector |
| Fails after "unrelated" merge | Hidden coupling to app-level fixture/seed data | Make the test own its data; delete the shared seed dependency |
| Timeout on navigation | Third-party script/analytics blocking load | Block third-party routes in test config; wait on app-ready signal, not `load` |
