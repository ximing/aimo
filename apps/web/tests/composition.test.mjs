import assert from 'node:assert/strict';
import test from 'node:test';
import {
  documentWithSources,
  moveSource,
  remapReferences,
  sourceName,
} from '../src/pages/home/components/composition.ts';

const sources = [
  { memoId: 'first', content: '记录一\n详细内容' },
  { memoId: 'second', content: '记录二' },
  { memoId: 'a/b&c', content: '', attachments: [{ filename: '闪记.wav' }] },
];

test('moving material leaves the original citation order intact', () => {
  const order = moveSource(sources, 2, 0);
  assert.deepEqual(order.map((item) => item.memoId), ['a/b&c', 'first', 'second']);
  assert.deepEqual(sources.map((item) => item.memoId), ['first', 'second', 'a/b&c']);
  assert.equal(moveSource(sources, -1, 0), sources);
  assert.equal(moveSource(sources, 0, sources.length), sources);
});

test('model citations map back to selection order in one pass', () => {
  const order = moveSource(sources, 0, 2);
  const numbers = order.map((item) => sources.indexOf(item) + 1);
  assert.equal(remapReferences('甲[1][2] 乙[3] 丙[1] [其他]', numbers), '甲[2][3] 乙[1] 丙[2] [其他]');
});

test('references prefer the first line and fall back to an attachment name', () => {
  assert.equal(sourceName(sources[0]), '记录一');
  assert.equal(sourceName(sources[2]), '闪记.wav');
  assert.equal(sourceName({ content: '   ' }), '附件笔记');
});

test('saved and exported Markdown use stable encoded links and plain reference labels', () => {
  const items = [...sources, { memoId: 'fourth', content: '记录](fake) [四]' }];
  assert.equal(
    documentWithSources('  结论 [3]\n', items, 'https://example.test'),
    [
      '结论 [3]', '', '## 参考笔记', '',
      '- [1] [记录一](https://example.test/home?memo=first&view=card)',
      '- [2] [记录二](https://example.test/home?memo=second&view=card)',
      '- [3] [闪记.wav](https://example.test/home?memo=a%2Fb%26c&view=card)',
      '- [4] [记录 (fake)  四 ](https://example.test/home?memo=fourth&view=card)',
    ].join('\n')
  );
});
