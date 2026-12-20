export const MAX_HARNESS_QUESTIONS = 4;

export type HarnessQuestionOption = {
  id: string;
  label: string;
  recommended?: boolean;
};

export type HarnessQuestion = {
  id: string;
  title: string;
  options: HarnessQuestionOption[];
  allowOther?: boolean;
};

export const mockHarnessQuestions: HarnessQuestion[] = [
  {
    id: 'next-step',
    title: 'What should I do next?',
    options: [
      { id: 'refactor', label: 'Refactor while you’re in there', recommended: true },
      { id: 'minimal', label: 'Keep it minimal' },
      { id: 'plan', label: 'Show me a plan first' },
    ],
    allowOther: true,
  },
  {
    id: 'scope',
    title: 'How much should I take on?',
    options: [
      { id: 'small-cleanup', label: 'A small cleanup around this change', recommended: true },
      { id: 'targeted', label: 'Only the targeted fix' },
      { id: 'full-pass', label: 'A deeper cleanup of the area' },
    ],
    allowOther: true,
  },
  {
    id: 'finish',
    title: 'How should I finish?',
    options: [
      { id: 'tests-build', label: 'Run tests and a build', recommended: true },
      { id: 'tests', label: 'Run tests only' },
      { id: 'stop', label: 'Stop when the code looks right' },
    ],
    allowOther: true,
  },
];
