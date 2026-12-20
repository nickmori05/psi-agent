import { useEffect, useRef, useState } from 'react';
import { models } from './data';
import { createPortal } from 'react-dom';
import { permissionModes, type PermissionMode } from './lib/permissions';
import {
  Check,
  ChevronDown,
  Cpu,
  Eye,
  EyeOff,
  Plus,
  Plug,
  Settings as SettingsIcon,
  Shield,
  Trash2,
  X,
  type LucideIcon,
} from 'lucide-react';

type SectionId = 'general' | 'models' | 'mcps' | 'permissions';

type Section = { id: SectionId; label: string; icon: LucideIcon };

type Provider = {
  id: string;
  name: string;
  link: string;
  apiKey: string;
  main: boolean;
};

const defaultProviders: Provider[] = [
  { id: 'deepseek', name: 'DeepSeek', link: 'https://api.deepseek.com', apiKey: '', main: true },
];

const PROVIDERS_STORAGE_KEY = 'psi-code:api-providers:v1';

type McpServer = {
  id: string;
  name: string;
  transport: 'stdio' | 'http';
  command: string;
  url: string;
  enabled: boolean;
};

const MCP_STORAGE_KEY = 'psi-code:mcp-servers:v1';

const sections: Section[] = [
  { id: 'general', label: 'General', icon: SettingsIcon },
  { id: 'models', label: 'Models', icon: Cpu },
  { id: 'mcps', label: 'MCPs', icon: Plug },
  { id: 'permissions', label: 'Permissions', icon: Shield },
];

export default function SettingsView({
  onClose,
  theme,
  onThemeChange,
  model,
  onModelChange,
  sendBehavior,
  onSendBehaviorChange,
  permissionMode,
  onPermissionModeChange,
  initialSection = 'general',
}: {
  onClose: () => void;
  theme: string;
  onThemeChange: (value: string) => void;
  model: string;
  onModelChange: (value: string) => void;
  sendBehavior: string;
  onSendBehaviorChange: (value: string) => void;
  permissionMode: PermissionMode;
  onPermissionModeChange: (value: PermissionMode) => void;
  initialSection?: SectionId;
}) {
  const [active, setActive] = useState<SectionId>(initialSection);
  const [mcpServers, setMcpServers] = useState<McpServer[]>(() => {
    try {
      const saved = JSON.parse(localStorage.getItem(MCP_STORAGE_KEY) ?? '[]');
      if (Array.isArray(saved)) return saved as McpServer[];
    } catch { /* ignore */ }
    return [];
  });
  const [providers, setProviders] = useState<Provider[]>(() => {
    try {
      const saved = JSON.parse(localStorage.getItem(PROVIDERS_STORAGE_KEY) ?? 'null');
      if (Array.isArray(saved) && saved.length > 0) return saved as Provider[];
    } catch { /* ignore */ }
    return defaultProviders;
  });

  useEffect(() => {
    try { localStorage.setItem(PROVIDERS_STORAGE_KEY, JSON.stringify(providers)); } catch { /* ignore */ }
  }, [providers]);

  useEffect(() => {
    try { localStorage.setItem(MCP_STORAGE_KEY, JSON.stringify(mcpServers)); } catch { /* ignore */ }
  }, [mcpServers]);

  function addProvider() {
    setProviders((items) => [
      ...items,
      { id: `provider-${Date.now()}`, name: 'New provider', link: '', apiKey: '', main: items.length === 0 },
    ]);
  }

  function updateProvider(id: string, field: 'name' | 'link' | 'apiKey', value: string) {
    setProviders((items) => items.map((item) => item.id === id ? { ...item, [field]: value } : item));
  }

  function removeProvider(id: string) {
    setProviders((items) => {
      const next = items.filter((item) => item.id !== id);
      if (next.length > 0 && !next.some((item) => item.main)) {
        next[0] = { ...next[0], main: true };
      }
      return next;
    });
  }

  function setMainProvider(id: string) {
    setProviders((items) => items.map((item) => ({ ...item, main: item.id === id })));
  }

  function addMcpServer() {
    setMcpServers((items) => [
      ...items,
      { id: `mcp-${Date.now()}`, name: 'New MCP server', transport: 'stdio', command: '', url: '', enabled: false },
    ]);
  }

  function updateMcpServer(id: string, field: 'name' | 'transport' | 'command' | 'url', value: string) {
    setMcpServers((items) => items.map((item) => item.id === id ? { ...item, [field]: value } : item));
  }

  function removeMcpServer(id: string) {
    setMcpServers((items) => items.filter((item) => item.id !== id));
  }

  function toggleMcpServer(id: string) {
    setMcpServers((items) => items.map((item) => item.id === id ? { ...item, enabled: !item.enabled } : item));
  }

  return (
    <div
      className="settings-overlay"
      role="dialog"
      aria-modal="true"
      aria-label="Psi Code settings"
      onMouseDown={(event) => { if (event.target === event.currentTarget) onClose(); }}
    >
      <div className="settings-window">
        <aside className="settings-nav">
          <div className="settings-nav-title">Settings</div>
          <nav>
            {sections.map((section) => {
              const Icon = section.icon;
              return (
                <button
                  key={section.id}
                  className={`settings-nav-item ${active === section.id ? 'active' : ''}`}
                  onClick={() => setActive(section.id)}
                >
                  <Icon size={16} strokeWidth={1.8} />
                  <span>{section.label}</span>
                </button>
              );
            })}
          </nav>
        </aside>

        <button className="settings-close" onClick={onClose} aria-label="Close settings">
          <X size={18} strokeWidth={1.7} />
        </button>
        <main className="settings-main">
          <div className="settings-scroll">
            {active === 'general' ? (
              <GeneralPage
                theme={theme}
                setTheme={onThemeChange}
                sendBehavior={sendBehavior}
                setSendBehavior={onSendBehaviorChange}
              />
            ) : active === 'models' ? (
              <ModelPage
                model={model}
                setModel={onModelChange}
                providers={providers}
                addProvider={addProvider}
                updateProvider={updateProvider}
                removeProvider={removeProvider}
                setMainProvider={setMainProvider}
              />
            ) : active === 'permissions' ? (
              <PermissionsPage
                mode={permissionMode}
                onChange={onPermissionModeChange}
              />
            ) : (
              <McpPage
                servers={mcpServers}
                addServer={addMcpServer}
                updateServer={updateMcpServer}
                removeServer={removeMcpServer}
                toggleServer={toggleMcpServer}
              />
            )}
          </div>
        </main>
      </div>
    </div>
  );
}

function GeneralPage({
  theme,
  setTheme,
  sendBehavior,
  setSendBehavior,
}: {
  theme: string;
  setTheme: (value: string) => void;
  sendBehavior: string;
  setSendBehavior: (value: string) => void;
}) {
  return (
    <>
      <h2>General</h2>
      <section className="settings-section">
        <h3>Appearance</h3>
        <div className="settings-card">
          <div className="setting-row">
            <span>Theme</span>
            <div className="segmented">
              {['Dark', 'System', 'Light'].map((value) => (
                <button key={value} className={theme === value ? 'active' : ''} onClick={() => setTheme(value)}>{value}</button>
              ))}
            </div>
          </div>
        </div>
      </section>
      <section className="settings-section">
        <h3>Send behavior</h3>
        <div className="settings-card">
          <div className="setting-row description-row">
            <div>
              <div className="setting-title">While the agent is running</div>
              <div className="setting-description">Steer adds your message to the current turn. Queue holds it above the composer until the turn finishes. Interrupt stops the turn and sends it immediately.</div>
            </div>
            <div className="segmented">
              {['Steer', 'Queue', 'Interrupt'].map((value) => (
                <button key={value} className={sendBehavior === value ? 'active' : ''} onClick={() => setSendBehavior(value)}>{value}</button>
              ))}
            </div>
          </div>
        </div>
      </section>
      <section className="settings-section">
        <h3>Remote &amp; cloud</h3>
        <div className="settings-card">
          <div className="setting-row description-row">
            <div>
              <div className="setting-title">Psi Code from your phone</div>
              <div className="setting-description">The remote console runs the same harness on this Mac. It is protected by Cloudflare Access and your email one-time PIN.</div>
            </div>
            <a className="settings-link" href="https://code.example.com" target="_blank" rel="noreferrer">Open remote ↗</a>
          </div>
          <div className="setting-row description-row">
            <div>
              <div className="setting-title">Cloud chat history</div>
              <div className="setting-description">A synced, read-only copy of your chats protected by the same Cloudflare Access login. The engine and API key stay on this Mac.</div>
            </div>
            <a className="settings-link" href="https://code.example.com/cloud" target="_blank" rel="noreferrer">Open cloud history ↗</a>
          </div>
        </div>
      </section>
    </>
  );
}

function PermissionsPage({
  mode,
  onChange,
}: {
  mode: PermissionMode;
  onChange: (value: PermissionMode) => void;
}) {
  const current = permissionModes.find((item) => item.value === mode) ?? permissionModes[0];
  return (
    <>
      <h2>Permissions</h2>
      <p className="settings-lead">Choose when Psi Code asks before acting. Routine work in the current folder should not interrupt you.</p>
      <section className="settings-section">
        <h3>Mode</h3>
        <div className="settings-card">
          <div className="setting-row description-row">
            <div>
              <div className="setting-title">{current.label}</div>
              <div className="setting-description">{current.description}</div>
            </div>
            <div className="segmented">
              {permissionModes.map((item) => (
                <button
                  key={item.value}
                  className={mode === item.value ? 'active' : ''}
                  onClick={() => onChange(item.value)}
                >
                  {item.label}
                </button>
              ))}
            </div>
          </div>
        </div>
      </section>
      <p className="settings-note">Ask is the default. In Auto mode, Psi Code will not stop for confirmation, even for destructive commands or files outside this folder.</p>
    </>
  );
}

function ModelPage({
  model,
  setModel,
  providers,
  addProvider,
  updateProvider,
  removeProvider,
  setMainProvider,
}: {
  model: string;
  setModel: (value: string) => void;
  providers: Provider[];
  addProvider: () => void;
  updateProvider: (id: string, field: 'name' | 'link' | 'apiKey', value: string) => void;
  removeProvider: (id: string) => void;
  setMainProvider: (id: string) => void;
}) {
  const mainProvider = providers.find((provider) => provider.main) ?? providers[0];
  // In the real app this comes from the provider's models endpoint for the key in use.
  const modelOptions = [...new Set(models.map((option) => option.name))];
  const effort = models.find((option) => option.name === model)?.effort ?? 'Medium';

  return (
    <>
      <h2>Models</h2>
      <section className="settings-section">
        <h3>Model</h3>
        <div className="settings-card">
          <div className="setting-row">
            <span>Default model</span>
            <ModelDropdown
              value={model}
              onChange={setModel}
              options={modelOptions}
              providerName={mainProvider?.name || 'DeepSeek'}
            />
          </div>
          <div className="setting-row description-row">
            <div>
              <div className="setting-title">Reasoning effort</div>
              <div className="setting-description">Medium balances speed and depth for normal edits. Pro adds a High-effort route.</div>
            </div>
            <span className="setting-muted">{effort}</span>
          </div>
        </div>
      </section>
      <section className="settings-section">
        <h3>API providers</h3>
        <div className="provider-list">
          {providers.map((provider) => (
            <ProviderCard
              key={provider.id}
              provider={provider}
              canRemove={providers.length > 1}
              onUpdate={updateProvider}
              onRemove={removeProvider}
              onSetMain={setMainProvider}
            />
          ))}
        </div>
        <button type="button" className="soft-button provider-add" onClick={addProvider}>
          <Plus size={13} /> Add provider
        </button>
        <p className="provider-note">Keys are stored locally in this browser. The main provider is used by default.</p>
      </section>
    </>
  );
}

function ProviderCard({
  provider,
  canRemove,
  onUpdate,
  onRemove,
  onSetMain,
}: {
  provider: Provider;
  canRemove: boolean;
  onUpdate: (id: string, field: 'name' | 'link' | 'apiKey', value: string) => void;
  onRemove: (id: string) => void;
  onSetMain: (id: string) => void;
}) {
  const [showKey, setShowKey] = useState(false);

  return (
    <div className={`provider-card ${provider.main ? 'is-main' : ''}`}>
      <div className="provider-head">
        <input
          className="provider-name-input"
          value={provider.name}
          onChange={(event) => onUpdate(provider.id, 'name', event.target.value)}
          placeholder="Provider name"
          aria-label="Provider name"
          spellCheck={false}
        />
        {provider.main ? (
          <span className="provider-main-badge">Main</span>
        ) : (
          <button type="button" className="provider-text-button" onClick={() => onSetMain(provider.id)}>Set as main</button>
        )}
        {canRemove && (
          <button
            type="button"
            className="provider-icon-button"
            onClick={() => onRemove(provider.id)}
            aria-label={`Remove ${provider.name || 'provider'}`}
            title="Remove provider"
          >
            <Trash2 size={13} />
          </button>
        )}
      </div>
      <label className="provider-field">
        <span>API link</span>
        <input
          type="url"
          value={provider.link}
          onChange={(event) => onUpdate(provider.id, 'link', event.target.value)}
          placeholder="https://api.example.com"
          spellCheck={false}
        />
      </label>
      <label className="provider-field">
        <span>API key</span>
        <span className="provider-key">
          <input
            type={showKey ? 'text' : 'password'}
            value={provider.apiKey}
            onChange={(event) => onUpdate(provider.id, 'apiKey', event.target.value)}
            placeholder="Paste API key"
            autoComplete="off"
            spellCheck={false}
          />
          <button
            type="button"
            className="provider-icon-button"
            onClick={() => setShowKey((value) => !value)}
            aria-label={showKey ? 'Hide API key' : 'Show API key'}
            title={showKey ? 'Hide API key' : 'Show API key'}
          >
            {showKey ? <EyeOff size={13} /> : <Eye size={13} />}
          </button>
        </span>
      </label>
    </div>
  );
}

function McpPage({
  servers,
  addServer,
  updateServer,
  removeServer,
  toggleServer,
}: {
  servers: McpServer[];
  addServer: () => void;
  updateServer: (id: string, field: 'name' | 'transport' | 'command' | 'url', value: string) => void;
  removeServer: (id: string) => void;
  toggleServer: (id: string) => void;
}) {
  return (
    <>
      <h2>MCPs</h2>
      <p className="settings-lead">Connect Model Context Protocol servers to extend Psi Code with tools and resources.</p>
      <section className="settings-section">
        <h3>Built in</h3>
        <div className="mcp-builtins">
          {[
            ['filesystem', 'Reads and writes inside the Psi workspace'],
            ['memory', 'Local knowledge-graph memory'],
            ['thinking', 'Structured sequential reasoning'],
            ['knowledge', 'Shared Firestore knowledge store'],
            ['questions', 'Structured ask_user_question cards'],
          ].map(([name, description]) => (
            <div className="mcp-builtin-row" key={name}>
              <span className="mcp-builtin-dot" aria-hidden="true" />
              <span className="mcp-builtin-name">{name}</span>
              <span className="mcp-builtin-description">{description}</span>
            </div>
          ))}
        </div>
        <p className="provider-note">These launch automatically for each engine session. Custom servers below are stored locally while their runtime wiring is finalized.</p>
      </section>
      <section className="settings-section">
        <h3>Custom servers</h3>
        {servers.length === 0 ? (
          <div className="mcp-empty">
            <div className="mcp-empty-icon"><Plug size={18} /></div>
            <div className="mcp-empty-title">No MCP servers</div>
            <div className="mcp-empty-copy">Add a local stdio server or a remote HTTP endpoint. The host process manages connections and exposes their tools to the agent.</div>
          </div>
        ) : (
          <div className="provider-list">
            {servers.map((server) => (
              <McpServerCard
                key={server.id}
                server={server}
                onUpdate={updateServer}
                onRemove={removeServer}
                onToggle={toggleServer}
              />
            ))}
          </div>
        )}
        <button type="button" className="soft-button provider-add" onClick={addServer}>
          <Plus size={13} /> Add MCP server
        </button>
        <p className="provider-note">Connections run in the Psi Code host process, not in this browser.</p>
      </section>
    </>
  );
}

function McpServerCard({
  server,
  onUpdate,
  onRemove,
  onToggle,
}: {
  server: McpServer;
  onUpdate: (id: string, field: 'name' | 'transport' | 'command' | 'url', value: string) => void;
  onRemove: (id: string) => void;
  onToggle: (id: string) => void;
}) {
  return (
    <div className={`provider-card mcp-card ${server.enabled ? 'is-main' : ''}`}>
      <div className="provider-head">
        <input
          className="provider-name-input"
          value={server.name}
          onChange={(event) => onUpdate(server.id, 'name', event.target.value)}
          placeholder="Server name"
          aria-label="MCP server name"
          spellCheck={false}
        />
        <button
          type="button"
          className="provider-icon-button"
          onClick={() => onRemove(server.id)}
          aria-label={`Remove ${server.name || 'MCP server'}`}
          title="Remove server"
        >
          <Trash2 size={13} />
        </button>
      </div>
      <div className="provider-field">
        <span>Transport</span>
        <div className="segmented mcp-transport">
          {(['stdio', 'http'] as const).map((transport) => (
            <button
              key={transport}
              type="button"
              className={server.transport === transport ? 'active' : ''}
              onClick={() => onUpdate(server.id, 'transport', transport)}
            >
              {transport === 'stdio' ? 'STDIO' : 'HTTP'}
            </button>
          ))}
        </div>
      </div>
      <label className="provider-field">
        <span>{server.transport === 'stdio' ? 'Command' : 'URL'}</span>
        <input
          value={server.transport === 'stdio' ? server.command : server.url}
          onChange={(event) => onUpdate(server.id, server.transport === 'stdio' ? 'command' : 'url', event.target.value)}
          placeholder={server.transport === 'stdio' ? 'npx -y @modelcontextprotocol/server-filesystem .' : 'https://mcp.example.com/mcp'}
          spellCheck={false}
        />
      </label>
      <div className="mcp-card-footer">
        <span>{server.enabled ? 'Enabled' : 'Disabled'}</span>
        <button
          type="button"
          className={`toggle ${server.enabled ? 'on' : ''}`}
          onClick={() => onToggle(server.id)}
          aria-label={server.enabled ? 'Disable MCP server' : 'Enable MCP server'}
          aria-pressed={server.enabled}
        >
          <span />
        </button>
      </div>
    </div>
  );
}

function ModelDropdown({
  value,
  onChange,
  options,
  providerName,
}: {
  value: string;
  onChange: (value: string) => void;
  options: string[];
  providerName: string;
}) {
  const [open, setOpen] = useState(false);
  const [position, setPosition] = useState({ top: 0, left: 0 });
  const buttonRef = useRef<HTMLButtonElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    const close = (event: PointerEvent) => {
      const target = event.target as Node | null;
      if (menuRef.current?.contains(target) || buttonRef.current?.contains(target)) return;
      setOpen(false);
    };
    const escape = (event: globalThis.KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false);
    };
    document.addEventListener('pointerdown', close, true);
    window.addEventListener('keydown', escape);
    return () => {
      document.removeEventListener('pointerdown', close, true);
      window.removeEventListener('keydown', escape);
    };
  }, [open]);

  function toggle() {
    if (open) {
      setOpen(false);
      return;
    }
    const rect = buttonRef.current?.getBoundingClientRect();
    if (rect) {
      const menuHeight = 76;
      setPosition({
        top: rect.bottom + menuHeight + 8 < window.innerHeight ? rect.bottom + 4 : Math.max(8, rect.top - menuHeight - 4),
        left: Math.max(8, Math.min(rect.right - 200, window.innerWidth - 208)),
      });
    }
    setOpen(true);
  }

  return (
    <>
      <button
        ref={buttonRef}
        type="button"
        className={`model-select ${open ? 'open' : ''}`}
        onClick={toggle}
        aria-haspopup="listbox"
        aria-expanded={open}
      >
        <span className="model-select-value">
          <span>{value}</span>
        </span>
        <ChevronDown size={14} className="model-select-chevron" />
      </button>
      {open && createPortal(
        <div ref={menuRef} className="model-select-menu" role="listbox" style={{ top: position.top, left: position.left }}>
          <div className="model-select-group">{providerName}</div>
          {options.map((option) => (
            <button
              key={option}
              type="button"
              className={`model-select-option ${value === option ? 'active' : ''}`}
              role="option"
              aria-selected={value === option}
              onClick={() => {
                onChange(option);
                setOpen(false);
              }}
            >
              <span className="model-select-option-label">{option}</span>
              {value === option && <Check size={13} />}
            </button>
          ))}
        </div>,
        document.querySelector('.app-shell') ?? document.body,
      )}
    </>
  );
}
