// Index natural-language literals in the frozen agent-facing runtime surfaces.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import ts from 'typescript';

const audit = path.dirname(fileURLToPath(import.meta.url));
const source = process.argv[2];
const surfaces = JSON.parse(fs.readFileSync(path.join(audit, 'surfaces.json'), 'utf8'));
const rows = [];
function add(surface, first, last, value) {
  for (const piece of value.split(/(?<=[。！？；])|\n/u)) {
    const text = piece.trim();
    if (!/[\p{Script=Han}]/u.test(text) && !/[A-Za-z]+ [A-Za-z]+ [A-Za-z]+/.test(text)) continue;
    const category = /建议|偏好|视情况|确实需要|适合|必要时|优先|明确要求|用户确认|不要猜/.test(text) ? 'J'
      : /只读|拒绝|权限|版本|范围|必须|不得|校验|\.schema|schemaVersion|requestID|expectedVersion|幂等/.test(text) ? 'M'
      : /单位|接口|工具|返回|读取|生成|提供|保存|显示|字段|模式|可用|用 MCP|读写/.test(text) ? 'D' : 'J';
    rows.push({path: surface.path, firstLine: first, lastLine: last, surface: surface.surface, text,
      category, disposition: surface.disposition});
  }
}
for (const surface of surfaces.additionalSurfaces) {
  const text = fs.readFileSync(path.join(source, surface.path), 'utf8');
  const lines = text.split(/\r?\n/);
  if (surface.path.endsWith('.swift') || surface.path.endsWith('.json')) {
    for (let line = surface.start; line <= surface.end; line++) {
      for (const match of (lines[line - 1] ?? '').matchAll(/"((?:\\.|[^"\\])*)"/g)) {
        add(surface, line, line, match[1]);
      }
    }
    continue;
  }
  const file = ts.createSourceFile(surface.path, text, ts.ScriptTarget.Latest, true);
  function visit(node) {
    const isText = ts.isStringLiteralLike(node) || ts.isTemplateMiddle(node) || ts.isTemplateTail(node) || ts.isTemplateHead(node);
    if (isText) {
      const first = file.getLineAndCharacterOfPosition(node.getStart(file)).line + 1;
      const last = file.getLineAndCharacterOfPosition(node.end).line + 1;
      if (first >= surface.start && last <= surface.end) add(surface, first, last, node.text);
    }
    ts.forEachChild(node, visit);
  }
  visit(file);
}
fs.writeFileSync(path.join(audit, '../../validation/context-audit/runtime-statements.json'),
  JSON.stringify(rows, null, 2) + '\n');
console.log(rows.length + ' embedded natural-language fragments');
