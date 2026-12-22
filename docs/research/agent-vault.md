# What Agent Vault needs to run next to Infisical

Research for [#5](https://github.com/Abdullah0297445/wakeel/issues/5). Checked on 2026-12-20 against Infisical's docs, Infisical's source code and the `infisical/cli` image.

## Short answer

- Agent Vault is part of the Infisical server. Its projects, services, access bundles and sessions live in Infisical. No extra server container is needed. [1][2]
- Only the proxy runs on its own. It is the `infisical/cli` image started with `agent-vault proxy`. It listens on port `17323`. [3][4]
- An optional MCP gateway is the same image started with `agent-vault mcp-gateway`. It listens on port `17324`. It is for apps that sign in to Infisical instead of using a proxy. [5]
- Each needs two settings: the Infisical address and its own token. Each keeps a small cache in a volume. [3][4]
- All five wakeel APIs take a static key in a header, so the proxy can attach it. Metabase's MCP endpoint is the one gap: its docs describe OAuth only. [6]-[11]
- It fits wakeel as its own Compose project.
- Main risk: Agent Vault is in preview, and its server code sits under Infisical's enterprise licence. [12][13]

## Two products share the name

| | Agent Vault in Infisical | The `Infisical/agent-vault` repo |
|---|---|---|
| What it is | A product inside the Infisical platform | The first, standalone binary with its own vault |
| Image | `infisical/cli` for the proxy, `infisical/infisical` for the rest | `infisical/agent-vault` |
| Ports | `17323` proxy, `17324` MCP gateway | `14321` UI and API, `14322` proxy |
| Storage | Infisical's own Postgres | SQLite, or its own Postgres |
| Status | Recommended by Infisical | "No longer maintained" |

Infisical's product page says the repo "is no longer maintained" and that the built-in product "is what we recommend for any new setup". [12] The repo's README says the same at its top. [14] The rest of this note covers only Agent Vault in Infisical.

## What runs where

| Piece | Runs in | Image | Port | Storage | Settings |
|---|---|---|---|---|---|
| Control plane: projects, services, access bundles, sessions | The Infisical server | `infisical/infisical` | Infisical's own | Infisical's Postgres | None extra |
| Proxy | Its own container | `infisical/cli` | `17323`, plain HTTP | A cache at `/etc/infisical/agent-vault` | `INFISICAL_DOMAIN`, `INFISICAL_AGENT_VAULT_PROXY_TOKEN` |
| MCP gateway, optional | Its own container | `infisical/cli` | `17324` | A cache at `/etc/infisical/agent-vault-mcp-gateway` | `INFISICAL_DOMAIN`, `INFISICAL_AGENT_VAULT_MCP_GATEWAY_TOKEN`, `--tls-enabled=false` behind Traefik |

Sources: [2][3][4][5].

Facts about the proxy:

- The image runs as root, on Alpine, with `infisical` as its entrypoint. So the command is `agent-vault proxy`. Checked by running `infisical/cli:0.46.3`.
- On start, the proxy calls `/api/v1/agent-vault/proxy/bootstrap` on `INFISICAL_DOMAIN`. It retries for 60 seconds. Then it starts from its cache, or exits if it has none. Checked by running it, and in [3][4].
- `INFISICAL_DOMAIN` is required for a self-hosted Infisical. The default is Infisical's US cloud. [3]
- The proxy needs CLI version 0.44.7 or later to start from a proxy token. [15]
- It checks each live session with Infisical once per poll interval, 60 seconds by default. If Infisical is down, it keeps the last session data for five intervals. After that it refuses requests with a 502. It never forwards them without credentials. [3]
- Health check: `GET /_agent-vault/ca` returns 200 once the proxy has its settings. The image has `wget`. [3][15]
- One proxy serves only the sessions of its own Agent Vault project. A project can have up to 10 proxies. [3]

A sketch of the project, from the docs' own Docker examples [3][15]:

```yaml
name: agent-vault

services:
  proxy:
    image: infisical/cli:0.46.3
    command: ["agent-vault", "proxy"]
    environment:
      INFISICAL_DOMAIN: https://infisical.example.com
      INFISICAL_AGENT_VAULT_PROXY_TOKEN:
    volumes:
      - proxy-cache:/etc/infisical/agent-vault
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1:17323/_agent-vault/ca"]
      interval: 2s
      timeout: 3s
      retries: 3
      start_period: 60s

  mcp-gateway:
    image: infisical/cli:0.46.3
    command: ["agent-vault", "mcp-gateway", "--tls-enabled=false"]
    environment:
      INFISICAL_DOMAIN: https://infisical.example.com
      INFISICAL_AGENT_VAULT_MCP_GATEWAY_TOKEN:
    volumes:
      - mcp-gateway-cache:/etc/infisical/agent-vault-mcp-gateway

volumes:
  proxy-cache:
  mcp-gateway-cache:
```

Traefik routes a public name, such as `mcp.example.com`, to the gateway's port `17324`. The proxy publishes no port.

## What the Infisical server needs

- Nothing extra to turn Agent Vault on. A self-hosted Infisical with no licence has the product on. In the source, the free defaults set `agentVault: null`, and "null means available". Hooks are on too. [13][16]
- For the MCP gateway: `SITE_URL` set to Infisical's `https://` address. Apps send members there to sign in. [5]
- `ALLOW_INTERNAL_IP_CONNECTIONS` only if Infisical must reach an OAuth provider or MCP server on a private network. [7][17] It is not needed while services use the apps' public `https` addresses.
- Session logs need an enterprise licence on a self-hosted Infisical, plus an S3 bucket. Without them there are no session logs. [18][17]
- In the Infisical UI: create an Agent Vault project, its services and access bundles, a proxy (its token is shown once) and, if used, an MCP gateway (its token is shown once too). [3][5]
- A machine identity with Universal Auth for whatever creates sessions. [2][15]

## How each side authenticates

| From | To | Credential | How it travels |
|---|---|---|---|
| Proxy | Infisical | Proxy token | `INFISICAL_AGENT_VAULT_PROXY_TOKEN`, over Infisical's HTTPS |
| MCP gateway | Infisical | MCP gateway token | `INFISICAL_AGENT_VAULT_MCP_GATEWAY_TOKEN` |
| Session maker (a person, script or job) | Infisical | Infisical login, or a machine identity's client ID and secret | Infisical API or `infisical agent-vault sessions create` |
| Agent | Proxy | Session token | As the proxy password: `http://x-agent-vault:<session-token>@<proxy>:17323`. Plain text. |
| App such as Claude Code | MCP gateway | The member's own Infisical sign-in | OAuth, over HTTPS |
| Proxy or gateway | The app's API | The service's real key | A header the service defines |

Sources: [2][3][5][19][20].

A session is tied to one access bundle. It lasts until it expires or is revoked. It can have no expiry. [2][21] Revoking takes effect within one poll interval. [12]

The proxy reads HTTPS by acting as each site. It signs a certificate for the site with its own certificate authority (CA), so the agent must trust that CA. [2][20]

## How an agent is pointed at it

Three routes.

1. **The CLI wrapper.** `infisical agent-vault run --proxy <proxy>:17323 --session-token <token> -- claude`. It sets `HTTP_PROXY` and `HTTPS_PROXY`. It fetches the proxy's CA and sets `SSL_CERT_FILE`, `NODE_EXTRA_CA_CERTS`, `REQUESTS_CA_BUNDLE` and others. For Claude Code, it also adds the session's MCP servers with `--mcp-config`. It can create the session itself from an access bundle and revoke it on exit. [22][20][7]
2. **Plain proxy settings.** For an agent started another way, such as a container:
   - download the CA from `http://<proxy>:17323/_agent-vault/ca`,
   - set `HTTPS_PROXY` and `HTTP_PROXY` to `http://x-agent-vault:<session-token>@<proxy>:17323`,
   - point `NODE_EXTRA_CA_CERTS` or `SSL_CERT_FILE` at the CA,
   - set `NODE_USE_ENV_PROXY=1` for Node's built-in `fetch`. [19][20]
3. **The MCP gateway.** The app adds one MCP address, such as `https://mcp.example.com/mcp`, and the member signs in to Infisical. The app then sees the tools of every MCP service the member may use. No CA and no wrapper. Claude Code is on the list of apps an admin can allow. It covers MCP services only, not plain HTTP APIs. [5][23]

Limits of the proxy:

- HTTP/1.1 only. WebSocket and HTTP/2-only clients fail. [3]
- A local MCP server that the agent starts as a process is not an MCP service. Its HTTP calls can still go through the proxy as HTTP services. [7]
- The session token reaches the proxy in plain text. Infisical says to keep the proxy where only the agents can reach it, such as a container network. [3][20] So an agent outside the proxy's Docker network should not use it across the internet. It runs its own proxy beside it, or uses the MCP gateway.
- The default traffic policy forwards requests to any address and attaches keys only where a service matches. A stricter policy lets through only the services' addresses plus listed exceptions. [3]

### n8n's AI nodes

- n8n sends its nodes' HTTP traffic through `HTTP_PROXY` and `HTTPS_PROXY` when they are set. [24]
- So n8n can use the proxy route 2: proxy settings with a session token, and the CA in `NODE_EXTRA_CA_CERTS`.
- n8n would need a session with no expiry. That session token then becomes a long-lived secret in n8n's settings.
- Every node's traffic would go through the proxy, not just the AI nodes'.
- Whether n8n's AI nodes honour these variables is unconfirmed. A check is needed when this is wired.

## Which wakeel APIs it can front

The proxy's service types: Bearer (one header, `Authorization: Bearer <key>` by default; header name and prefix can change), Basic, OAuth, or pass-through. [19] Each service matches an address on port 443 unless a port is named. [19] The apps are reached at their public `https` names through Traefik, so the default port fits.

| App | API key header | Base path | Agent Vault service | MCP endpoint | Verdict |
|---|---|---|---|---|---|
| Kaneo | `Authorization: Bearer <key>` | `/api` | Bearer, default | `/api/mcp`, OAuth or device flow; API key unconfirmed | API: yes. MCP: unconfirmed |
| Outline | `Authorization: Bearer ol_api_…` | `POST /api/:method` | Bearer, default; path rules can limit methods | Not checked | API: yes |
| Twenty | `Authorization: Bearer <key>` | `/rest`, `/graphql` | Bearer, default | `/mcp`, same Bearer key | API and MCP: yes |
| n8n | `X-N8N-API-KEY: <key>` | `/api/v1` | Bearer, header renamed, prefix cleared | `/mcp-server/http`, its own Bearer token | API and MCP: yes |
| Metabase | `X-API-Key: <key>` | `/api` | Bearer, header `X-API-Key`, prefix cleared (Infisical's own example) | `/api/metabase-mcp`, OAuth only in the docs | API: yes. MCP: OAuth service, unconfirmed |

Sources: Kaneo [6], Outline [8], Twenty [9], n8n [10][25], Metabase [11][26], Agent Vault MCP services [7].

Notes:

- Kaneo limits each key to 100 requests a minute. [6]
- Generating a new n8n MCP token revokes the old one. [25]
- For Metabase's MCP, Infisical would do the OAuth sign-in and refresh itself. It must reach Metabase to do so. [7]

## Maturity

- **Preview.** The product page says: "It is currently in preview, so features and pricing may change." [12] The docs pages carry no preview label.
- **Release pace.** The proxy ships in the Infisical CLI. It had 15 releases between 2026-11-19 (v0.45.12) and 2026-12-19 (v0.46.3). [27] The server image had five releases between 2026-12-11 and 2026-12-18. [28] Agent Vault's first-project database migration is dated 2026-11-05. [29]
- **Licence.**
  - Infisical's code is MIT, except any `ee/` folder, which is under the Infisical Enterprise License. [30]
  - Agent Vault's server code sits in `backend/src/ee/`. [29]
  - The Enterprise License allows production use only with a subscription. Development and testing need none. [13]
  - Yet a self-hosted Infisical with no licence turns Agent Vault on. [16]
  - The pricing page says each product line has "an open-source core under the MIT license, free forever if you self-host". [31] It bills Agent Vault per brokered request on Infisical Cloud: 5,000 free a month, then $1 per 10,000. [31] The proxy docs place that cap on Infisical Cloud only. [3]
  - So the software works with no licence, but the licence text asks for a subscription in production. This is a grey area.
- **The CLI's own licence** follows the same rule: MIT except `ee/`. [32]

## Fit for wakeel

It fits as its own Compose project, `agent-vault`:

- Two services from one upstream image, with no build step.
- It reaches Infisical at Infisical's public `https` address, so it shares no network with the `infisical` project.
- The MCP gateway sits behind Traefik like any app.
- The proxy publishes no port. Agents that use it join its Docker network.
- Its only secrets are its two tokens. They can't come from Agent Vault itself. Where they come from, and the start order after Infisical, belong to the secrets and start-order tickets.

## Risks

1. **Preview and licence.** Features and pricing may change. Production use of the `ee/` code needs a subscription by the licence text, though the free build runs it.
2. **Plain-text session token.** The proxy must stay on a private Docker network.
3. **Fast churn.** Pin the `infisical/cli` and `infisical/infisical` tags, and upgrade them together.
4. **No session logs** on a self-hosted Infisical without an enterprise licence.
5. **Open default policy.** The proxy forwards requests to any address by default. Use the stricter policy.

Not checked here: a full run against a live self-hosted Infisical. The licence gating comes from reading the source, not from a running server.

## Sources

1. Agent Vault overview: https://infisical.com/docs/documentation/platform/agent-vault/overview
2. How Agent Vault works: https://infisical.com/docs/documentation/platform/agent-vault/how-it-works
3. Proxies: https://infisical.com/docs/documentation/platform/agent-vault/proxies
4. CLI reference, `agent-vault proxy` and `agent-vault mcp-gateway`: https://infisical.com/docs/cli/reference#agent-vault-proxy
5. MCP gateways: https://infisical.com/docs/documentation/platform/agent-vault/mcp-gateways
6. Kaneo API authentication: https://github.com/usekaneo/kaneo/blob/main/apps/docs/api-reference/authentication.mdx
7. Agent Vault MCP servers: https://infisical.com/docs/documentation/platform/agent-vault/mcp-servers
8. Outline API: https://www.getoutline.com/developers
9. Twenty API and MCP: https://docs.twenty.com/developers/extend/api and https://docs.twenty.com/developers/extend/mcp
10. n8n API authentication: https://docs.n8n.io/api/authentication/
11. Metabase API keys: https://www.metabase.com/docs/latest/people-and-groups/api-keys
12. Agent Vault product page: https://infisical.com/platform/agent-vault
13. Infisical Enterprise License: https://github.com/Infisical/infisical/blob/main/backend/src/ee/LICENSE.md
14. `Infisical/agent-vault` README: https://github.com/Infisical/agent-vault
15. Docker guide: https://infisical.com/docs/documentation/platform/agent-vault/guides/docker
16. Free self-hosted defaults: https://github.com/Infisical/infisical/blob/main/backend/src/domains/platform/license/ee/services/license-policy/default-features.ts and the rule "null means available" in https://github.com/Infisical/infisical/blob/main/backend/src/domains/platform/license/AGENTS.md
17. Self-hosting environment variables: https://infisical.com/docs/self-hosting/configuration/envars
18. Session logs: https://infisical.com/docs/documentation/platform/agent-vault/session-logs
19. HTTP API services and custom agents: https://infisical.com/docs/documentation/platform/agent-vault/http-apis and https://infisical.com/docs/documentation/platform/agent-vault/guides/custom-agent
20. Certificate trust: https://infisical.com/docs/documentation/platform/agent-vault/certificate-trust
21. Sessions: https://infisical.com/docs/documentation/platform/agent-vault/sessions
22. CLI reference, `agent-vault run`: https://infisical.com/docs/cli/reference#agent-vault-run
23. Claude, ChatGPT and other apps: https://infisical.com/docs/documentation/platform/agent-vault/guides/apps
24. n8n deployment variables: https://docs.n8n.io/hosting/configuration/environment-variables/deployment
25. n8n MCP server: https://docs.n8n.io/advanced-ai/accessing-n8n-mcp-server/
26. Metabase MCP: https://www.metabase.com/docs/latest/ai/mcp
27. Infisical CLI releases: https://github.com/Infisical/cli/releases
28. Infisical server image tags: https://hub.docker.com/r/infisical/infisical/tags
29. Agent Vault server code: https://github.com/Infisical/infisical/tree/main/backend/src/ee/services and https://github.com/Infisical/infisical/blob/main/backend/src/db/migrations/20261105120000_agent-vault-first-project.ts
30. Infisical licence: https://github.com/Infisical/infisical/blob/main/LICENSE
31. Infisical pricing: https://infisical.com/pricing
32. Infisical CLI licence: https://github.com/Infisical/cli/blob/main/LICENSE
