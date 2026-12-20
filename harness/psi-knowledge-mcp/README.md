# Psi Knowledge MCP

Shared MCP tools for the Psi knowledge API. The coding harness mounts this server with the official filesystem, memory, and sequential-thinking servers.

Reads the API URL and bearer token from `~/.psi/knowledge/url` and `~/.psi/knowledge/token` (mode 600), or from `PSI_KNOWLEDGE_URL` / `PSI_KNOWLEDGE_TOKEN`. The token is never passed in tool arguments or written to logs.
