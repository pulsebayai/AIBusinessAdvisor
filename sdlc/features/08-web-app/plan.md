# Plan: 08 web app
- [x] 1. W1, W2, W3, W5 on dev: code, tests, `deploy-dev` check — proof: the 6 commands in PR CI
- [ ] 2. W4 no-embedding header (`app.json`): built in PR 49, to be merged together with the production thread's `app.json` change
- [ ] 3. W6 publish step: built in PR 49 for staging, `prod` refused until its address is approved; called by the production thread's workflows, after Raja's approval
- [ ] 4. Installed-app check on a real Android phone and a real iPhone

## Session log
- 2026-12-25 · step 1 built by one session, not separate role agents. All web flows were also run in local Chromium against a fake auth server before CI.
