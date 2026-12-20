/**
 * Wraps each word in a rehype text node so React can mount new words as
 * streaming text arrives. Existing word spans are reconciled in place; only
 * newly appended spans receive the fade-in animation.
 */
export function rehypeStreamWords() {
  return (tree: unknown) => {
    const walk = (node: any) => {
      if (!node || !Array.isArray(node.children)) return;
      const children: any[] = [];
      for (const child of node.children) {
        if (child && child.type === 'text' && typeof child.value === 'string') {
          const parts = child.value.split(/(\s+)/);
          for (const part of parts) {
            if (!part) continue;
            if (/^\s+$/.test(part)) {
              children.push({ type: 'text', value: part });
            } else {
              children.push({
                type: 'element',
                tagName: 'span',
                properties: { className: ['stream-word'] },
                children: [{ type: 'text', value: part }],
              });
            }
          }
        } else {
          if (child && child.children) walk(child);
          children.push(child);
        }
      }
      node.children = children;
    };
    walk(tree);
  };
}
