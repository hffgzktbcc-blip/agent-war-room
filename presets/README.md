# Starter teams

A team is a preset that says which planner and builder to use, and which fallback
tiers run when Claude is resting. Pick one with `./setup.sh`, or switch any time.
Switching never touches your keys or your `config.sh`.

| Team | Cost | Planner | Builder | Keys it can use |
|---|---|---|---|---|
| Zero-Dollar Grinder (`zero-dollar`) | $0 | cheap model | fallback only: OpenCode free, NVIDIA free, OpenRouter free, Cloudflare, Gemini Flash-Lite | any one of OpenCode, NVIDIA, OpenRouter, Cloudflare, Gemini |
| Budget Hustler (`budget`) | about $10-20/month | cheap model | Sonnet while available, then free tiers, OpenCode Go, OpenRouter paid, extra Gemini, Kimi | OpenCode (Go plan), OpenRouter, optional Claude sign-in, any free keys |
| Heavyweight Council (`heavyweight`) | your Claude plan | Opus (read-only) | Sonnet; while resting, NVIDIA Kimi K3.1 Pro and Mistral Large 4 first, then the rest | Claude sign-in (checked, not typed), NVIDIA, optional fallback keys |
| Student / Teacher Pack (`student-teacher`) | $0 with GitHub Education | Copilot or cheap model | GitHub Copilot CLI, then free tiers only | GitHub sign-in (checked), optional free keys |

## Honest notes

- The strongest planners (Claude Opus, Gemini 4) are still better on the hardest
  planning and bugs. The free teams are for everyday volume at $0.
- Tiers whose key is missing are skipped quietly. A tier set to empty is off.
- Cloudflare needs both `cloudflare-key` and `cloudflare-account-id`; without
  them the tier is skipped quietly.
- The Student / Teacher Pack: if the Copilot CLI is not installed, it falls back
  to the free tiers and says so.
- A running job finishes on the old team. The new team applies from the next job.
  Switching never restarts or kills a running job.

## Files

Each preset is a plain shell file, like `config.sh`:

```
presets/zero-dollar.sh
presets/budget.sh
presets/heavyweight.sh
presets/student-teacher.sh
```

The active id lives in `~/.awr/active-preset`; the previous id lives in
`~/.awr/previous-preset` for `./setup.sh --undo`.
