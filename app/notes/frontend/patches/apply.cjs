/**
 * Patches @tiptap/markdown to handle HTML entities (&lt; &gt; &amp;) correctly.
 * See tiptap-markdown-html-entities.patch for details.
 *
 * Run: node patches/apply.js
 */
const fs = require('fs');
const path = require('path');

const file = path.join(__dirname, '..', 'node_modules', '@tiptap', 'markdown', 'dist', 'index.js');
let src = fs.readFileSync(file, 'utf8');

// 1. Add helper functions
const helpers = `// PATCH: HTML entity decode/encode helpers for angle brackets and ampersands
function decodeHTMLEntities(text) {
  return text.replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">");
}
function encodeHTMLEntities(text) {
  return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

`;

if (!src.includes('decodeHTMLEntities')) {
  src = src.replace('// src/utils.ts\n', helpers + '// src/utils.ts\n');
}

// 2 & 3. Parsing: decode entities in text tokens
// parseInlineTokens and parseFallbackToken both have: text: token.text || ""
// We need to be careful to only replace ones inside text-token creation, not html token handling.
// Both occur as:  text: token.text || ""  inside an object with type: "text"
src = src.replace(
  /(\{\s*type:\s*"text",\s*text:\s*)token\.text \|\| ""/g,
  '$1decodeHTMLEntities(token.text || "")'
);

// 4. Serialization: renderNodeToMarkdown — skip encoding for code contexts
src = src.replace(
  'return node.text || "";',
  'var _inCode = (parentNode && parentNode.type === "codeBlock") || (node.marks && node.marks.some(function(m) { return m.type === "code"; })); return _inCode ? (node.text || "") : encodeHTMLEntities(node.text || "");'
);

// 5. Serialization: renderNodesWithMarkBoundaries — skip encoding for code contexts
src = src.replace(
  'let textContent = node.text || "";',
  'var _inCode2 = (parentNode && parentNode.type === "codeBlock") || (node.marks && node.marks.some(function(m) { return m.type === "code"; })); let textContent = _inCode2 ? (node.text || "") : encodeHTMLEntities(node.text || "");'
);

fs.writeFileSync(file, src);
console.log('Patched @tiptap/markdown for HTML entity handling.');
