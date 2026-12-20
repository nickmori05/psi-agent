export type SlashCommand = {
  command: string;
  description: string;
  usage?: string;
};

export const slashCommands: SlashCommand[] = [
  { command: 'compact', description: 'Summarize history to reclaim context' },
  { command: 'plan', description: 'Plan only; no edits', usage: '[task|off]' },
  { command: 'security-review', description: 'Security-focused review' },
  { command: 'permissions', description: 'Change permission mode (Ask/Auto)', usage: '[ask|auto]' },
  { command: 'recap', description: 'Summarize session state and recent work' },
  { command: 'context', description: 'Set context window size', usage: '<number>' },
  { command: 'side', description: 'Open a side chat in the right panel', usage: '[question]' },
];

export const commandDisplayLabel = (command: string) => command.charAt(0).toUpperCase() + command.slice(1);
const commandDisplayLabels = slashCommands.map((item) => commandDisplayLabel(item.command));
const commandDisplayLabelSet = new Set(commandDisplayLabels);
const commandHighlightPattern = new RegExp(`(\\b(?:${commandDisplayLabels.join('|')})\\b)`, 'g');

export function highlightPromptCommands(text: string) {
  return text.split(commandHighlightPattern).map((part, index) =>
    commandDisplayLabelSet.has(part)
      ? <span key={`${part}-${index}`} className="composer-command-token">{part}</span>
      : part,
  );
}
