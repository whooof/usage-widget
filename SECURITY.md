# Security policy

Please report suspected vulnerabilities through [GitHub private vulnerability reporting](https://github.com/whooof/usage-widget/security/advisories/new). Do not include credentials, OAuth tokens, or usage logs in a public issue.

UsageWidget processes coding-tool logs locally and stores its configuration,
cache, and rotating diagnostic logs with user-only permissions. It never reads
Claude Code OAuth credentials. Antigravity uses `agy usage --json` with a version-gated
`/quota` fallback. The CLI manages its own
sign-in and may make a network request to retrieve account quota. Separately, Ping My Agent defaults to sending
a fixed prompt through agy in a dedicated directory with plan mode and sandboxing.
This can consume quota or credits. Disable both groups in Antigravity settings
to prevent prompts. The widget records attempt state and success times locally.

The legacy Antigravity IDE fallback reads the same user's local language
server's CSRF argument and sends it only to the original HTTPS endpoint on
`127.0.0.1`. The endpoint uses a self-signed certificate.
HTTP redirects are refused, the
process must belong to the current user and resolve inside an Antigravity app bundle,
and response buffering is limited to 512 KiB. JSONL parsing uses 64 KiB chunks
and ignores lines larger than 8 MiB; statusLine input is limited to 1 MiB.
File locks have a deadline rather than blocking refresh indefinitely.

Automatic and manual account checks may contact the enabled providers.
Claude Code receives a restricted get_usage control request with no model
prompt. Codex uses the app-server account rate limits method.

Grok is off by default. Enabling it allows the widget to use the Grok CLI
usage command. If the installed CLI lacks that command, the widget reads
the existing xAI login from GROK_HOME/auth.json (default ~/.grok/auth.json)
and sends it only to https://cli-chat-proxy.grok.com/v1/billing over HTTPS.
The request uses a temporary session, normal certificate checks and no
redirects. Expired credentials require a fresh login through Grok.
