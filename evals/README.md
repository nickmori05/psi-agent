# Psi evals

Run a task against the live box:

```bash
python3 evals/run.py --list
python3 evals/run.py --task theinternet-login
python3 evals/run.py --all
python3 evals/run.py --all --include-slow   # includes demoqa
python3 evals/run.py --all --include-local  # local CAPTCHA fixtures
```

Each task is JSON in `evals/tasks/`. Checks are independent of the agent's answer:

- `answer_contains_all` / `answer_contains_any`
- `answer_regex`
- `min_chars` / `max_seconds`
- `remote_file` (downloads the file over IAP and verifies size; XLSX sheet/row checks)

Reports are written to `evals/reports/` and are gitignored because they can contain personal task output.

## Current public-sandbox suite

- `smoke-wikipedia` — browser smoke
- `filesystem-artifact` — shell + remote file
- `theinternet-login` — public login/logout
- `theinternet-controls` — dropdown, dynamic load, JS confirm, upload, new window
- `theinternet-download` — browser download + disk read
- `theinternet-basic-auth` — native HTTP basic-auth dialog
- `selenium-form` — clean official form fixture (fast form regression)
- `demoqa-form` — slow third-party form/date-picker regression (opt-in)
- `local-captcha`, `local-captcha-checkbox`, `local-captcha-grid`, `local-captcha-stuck` — local fixtures (opt-in; require `psi-captcha-http` on port 8099)
- `saucedemo-checkout` — fake store login/cart/checkout confirmation
- `demoqa-form` — messy form, date picker, modal
- `research-docx` — open research + citations + DOCX artifact

Brightspace/Gmail tasks are kept out of this public suite and should only be run deliberately.

## Real CAPTCHA checks (public demos)

These hit third-party sites and are network-dependent; they are for deliberate verification, not every run.

- `real-recaptcha` — Google reCAPTCHA v2 image grids
- `real-hcaptcha` — hCaptcha checkbox/drag completions
- `real-turnstile` — Cloudflare Turnstile checkbox

Latest full once-over: Google 105s, hCaptcha 49s, Turnstile 15s; all local CAPTCHA fixtures pass (8–19s, including the never-clearing stop test). The agent uses visible desktop clicks, a visual-only image path, and a native 2x screenshot-crop tool; hard stop at 180s. hCaptcha/Google can vary widely by challenge.

## Known gaps

- Chrome CDP now reconnects mid-task; browser health is checked each step and three failed restarts abort the task.
- JavaScript dialogs and native HTTP basic auth are covered; CAPTCHA is detected and handed to the user instead of bypassed.
- No task checkpoint/resume after a true server restart.
- Demoqa remains slow because its date picker is genuinely bad; it is opt-in via `--include-slow`.
- CAPTCHA detection is selector-based; unusual custom challenges may be missed.
- CAPTCHA attempts are capped at 3 attempts / 90 seconds; the local stuck fixture verifies it gives up.
