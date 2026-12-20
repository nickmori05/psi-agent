export type ToolName = 'web_search' | 'gmail_search' | 'gmail_read' | 'computer_task' | 'read_file' | 'remember' | 'search_code' | 'edit_file' | 'write_file' | 'run_command' | 'grep' | 'apply_patch' | 'think' | 'tool';

export type ToolStatus = 'working' | 'done' | 'failed';

export type ToolCard = {
  id: string;
  name: ToolName;
  label: string;
  detail?: string;
  meta?: string;
  input?: Record<string, unknown>;
  status: ToolStatus;
  computer?: boolean;
};

export type QuestionAnswer = {
  question: string;
  answer: string;
};

export type MessageAttachment = {
  id: string;
  name: string;
  mediaType: string;
  thumbnail?: string;
};

export type Message = {
  id: string;
  role: 'user' | 'assistant';
  text: string;
  time?: string;
  questionAnswers?: QuestionAnswer[];
  attachments?: MessageAttachment[];
  tag?: 'steering';
  steered?: boolean;
  tools?: ToolCard[];
  computer?: boolean;
  working?: boolean;
  thinking?: boolean;
  engineMessageId?: string;
};

export type Session = {
  id: string;
  title: string;
  repo: string;
  updatedAt: string;
  status: 'unread' | 'read' | 'question';
  pinned?: boolean;
  messages: Message[];
  subagentThreads?: Record<string, Message[]>;
};

export type Repo = {
  id: string;
  name: string;
  path: string;
};

export type ModelOption = {
  id: string;
  name: string;
  effort: string;
  note: string;
};

export const models: ModelOption[] = [
  { id: 'flash', name: 'DeepSeek V4.1 Flash', effort: 'Medium', note: 'Fast default with image and screenshot input' },
  { id: 'pro', name: 'DeepSeek V4 Pro', effort: 'High', note: 'Harder reasoning and larger edits; text only' },
];

const seedSessions: Session[] = [
  {
    id: 'general',
    title: 'Repo orientation',
    repo: 'psi',
    updatedAt: '1m',
    status: 'unread',
    messages: [
      { id: 'g1', role: 'user', text: 'Give me a quick tour of this repo.' },
      {
        id: 'g2',
        role: 'assistant',
        text: 'Psi Code lives in `app-layer/macos/psi-code`: the Tauri shell is in `src-tauri/`, the UI is in `src/`, and the ACP engine bridge is in `src-tauri/src/engine/manager.rs`.',
      },
    ],
  },
  {
    id: 'post-hoc',
    title: 'Command surface review',
    repo: 'psi',
    updatedAt: '8m',
    status: 'read',
    messages: [
      { id: 'p1', role: 'user', text: 'Check that the slash commands are wired correctly.' },
      {
        id: 'p2',
        role: 'assistant',
        text: 'The command menu dispatches `/context`, `/plan`, `/permissions`, `/recap`, `/security-review`, and `/compact`; `/side` opens the side chat.',
      },
    ],
  },
  {
    id: 'brightspace',
    title: 'Plan knowledge sync',
    repo: 'psi',
    updatedAt: '22m',
    status: 'question',
    messages: [
      { id: 'b1', role: 'user', text: 'How should Psi Chat read the shared knowledge store?' },
      {
        id: 'b2',
        role: 'assistant',
        text: 'Use the token-protected knowledge API. The client reads the URL from `~/.psi/knowledge/url` and keeps the bearer token in `~/.psi/knowledge/token` with mode 600.',
      },
    ],
  },
  {
    id: 'gmail',
    title: 'Secret handling audit',
    repo: 'psi',
    updatedAt: '1h',
    status: 'unread',
    messages: [
      { id: 'e1', role: 'user', text: 'Audit secret handling before we ship.' },
      {
        id: 'e2',
        role: 'assistant',
        text: 'The engine bridge scrubs unrelated `*_API_KEY`, `*_TOKEN`, `*_SECRET`, and `DSH_*` variables before spawning the harness child.',
      },
    ],
  },
];


export const initialSessions = seedSessions;

export function cloneInitialSessions(): Session[] {
  const sessions = JSON.parse(JSON.stringify(seedSessions)) as Session[];
  const clock = (relative: string) => {
    const match = relative.match(/^(\d+)([mh])$/);
    const minutes = relative === 'now' ? 0 : match ? Number(match[1]) * (match[2] === 'h' ? 60 : 1) : 0;
    return new Date(Date.now() - minutes * 60_000).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
  };
  return sessions.map((session) => ({
    ...session,
    messages: session.messages.map((message) =>
      message.role === 'user' && !message.time ? { ...message, time: clock(session.updatedAt) } : message,
    ),
  }));
}

type Reply = {
  text: string;
  tools?: Array<Omit<ToolCard, 'id' | 'status'>>;
  computer?: boolean;
};

export function mockReply(prompt: string): Reply {
  const p = prompt.toLowerCase().trim();

  if (/(brightspace|canvas|click|browser|desktop|terminal|on the vm|the vm|local file|download|sign in|log in)/.test(p)) {
    return {
      text: 'On it. Psi Computer is handling this one on the VM; I will report back here when it is done.',
      computer: true,
      tools: [
        {
          name: 'computer_task',
          label: 'computer_task',
          detail: prompt,
          computer: true,
        },
      ],
    };
  }

  if (/(gmail|email|inbox|mail)/.test(p)) {
    return {
      text: 'Checking Gmail through the official API. This does not wake the VM.',
      tools: [
        {
          name: 'gmail_search',
          label: 'gmail_search',
          detail: 'is:unread',
        },
      ],
    };
  }

  if (/(research|search|look up|google|find out|what is|who is|news)/.test(p)) {
    return {
      text: 'I can answer that from the web tools without touching the VM. Give me a second to pull the sources.',
      tools: [
        {
          name: 'web_search',
          label: 'web_search',
          detail: prompt,
        },
      ],
    };
  }

  if (/(joke|funny|laugh)/.test(p)) {
    return { text: 'Why do programmers prefer dark mode? Because light attracts bugs.' };
  }

  if (/(read|file|repo|code|fix|bug|test)/.test(p)) {
    return {
      text: 'I can look at the workspace from here. File reads and edits stay in Psi Code; the VM only wakes if you need something native or browser-driven.',
      tools: [
        {
          name: 'read_file',
          label: 'read_file',
          detail: 'src/App.tsx',
        },
      ],
    };
  }

  return {
    text: 'Got it. I can keep this in chat, search the web, or route a real computer task to Psi Computer — whichever the request actually needs.',
  };
}
