# Psi Questions MCP

A small MCP server that lets an agent ask structured questions through the native Psi Code question card.

The server writes pending questions to `~/.psi/questions/`; Psi Code polls that folder, shows the question card, and writes the user's answer back to the matching `.answer.json` file. The server never logs question content or answers.
