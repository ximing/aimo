import { MySqlDialect } from 'drizzle-orm/mysql-core';

import { AIV1Controller } from '../controllers/v1/ai.controller.js';
import { SpacedRepetitionController } from '../controllers/v1/spaced-repetition.controller.js';
import { getDatabase } from '../db/connection.js';
import { AIService } from '../services/ai.service.js';
import { getModelClient } from '../services/model-client.helper.js';
import { SpacedRepetitionService } from '../services/spaced-repetition.service.js';

import type { UserInfoDto } from '@aimo/dto';

jest.mock('../db/connection.js', () => ({ getDatabase: jest.fn() }));
jest.mock('../services/model-client.helper.js', () => ({ getModelClient: jest.fn() }));
jest.mock('../services/memo.service.js', () => ({ MemoService: class {} }));
jest.mock('../services/user-model.service.js', () => ({ UserModelService: class {} }));
jest.mock('../services/user-feature-config.service.js', () => ({
  UserFeatureConfigService: class {},
}));
jest.mock('../utils/logger.js', () => ({
  logger: { error: jest.fn(), warn: jest.fn(), info: jest.fn() },
}));

const user = { uid: 'owner' } as UserInfoDto;
const dialect = new MySqlDialect();

describe('combining selected memos', () => {
  const sources = ['b', 'empty', 'a'].map((memoId) => ({ memoId, updatedAt: 12 }));
  const brief = '本周小结';
  const rows = [
    { id: 'a', updatedAt: new Date(12), content: '调研' },
    { id: 'b', updatedAt: new Date(12), content: '开发' },
    { id: 'empty', updatedAt: new Date(12), content: '' },
  ];
  const lookup = jest.fn();
  const invoke = jest.fn();
  const service = new AIService(
    {} as never,
    {
      getDefaultModel: async () => ({ id: 'preferred' }),
    } as never
  );
  const controller = new AIV1Controller(service);

  beforeEach(() => {
    jest.clearAllMocks();
    lookup.mockResolvedValue(rows);
    (getDatabase as jest.Mock).mockReturnValue({
      select: () => ({ from: () => ({ where: lookup }) }),
    });
    (getModelClient as jest.Mock).mockResolvedValue({ invoke });
  });

  it('uses only the author’s live selections, keeps order and skips empty bodies without renumbering', async () => {
    invoke.mockResolvedValue({ content: '开发 [1] 与调研 [3]' });
    const result = await controller.compose({ sources, brief }, user);
    expect(result).toMatchObject({ code: 0, data: { draft: '开发 [1] 与调研 [3]' } });
    const query = dialect.sqlToQuery(lookup.mock.calls[0][0].getSQL());
    expect(query.params).toEqual(['owner', 0, 'b', 'empty', 'a']);
    expect(getModelClient).toHaveBeenCalledWith(expect.anything(), 'owner', 'preferred');
    expect(JSON.parse(invoke.mock.calls[0][0][1].content)).toEqual({
      brief,
      material: [
        { number: 1, text: '开发' },
        { number: 3, text: '调研' },
      ],
    });
  });

  it('does not invoke a model on anonymous, invalid or stale input', async () => {
    expect(await controller.compose({ sources, brief }, {} as UserInfoDto)).not.toMatchObject({
      code: 0,
    });
    for (const invalid of [
      [],
      sources.slice(0, 1),
      [sources[0], sources[0]],
      Array.from({ length: 21 }, (_, index) => ({ memoId: 'memo' + index, updatedAt: 12 })),
      [sources[0], { memoId: 'missing', updatedAt: 12 }],
      [sources[0], { memoId: 'a', updatedAt: 13 }],
      sources.slice(0, 2),
    ]) {
      expect(await controller.compose({ sources: invalid, brief }, user)).not.toMatchObject({
        code: 0,
      });
    }
    expect(getModelClient).not.toHaveBeenCalled();
  });

  it('rejects missing and fabricated citations, including a reference to a pure attachment', async () => {
    for (const content of ['没有引用', '附件 [2]', '其他内容 [88]']) {
      invoke.mockResolvedValueOnce({ content });
      expect(await controller.compose({ sources, brief }, user)).not.toMatchObject({ code: 0 });
    }
  });
});

describe('review writes from multiple clients', () => {
  const at = new Date('2026-12-29T00:00:00.123Z');
  const current = {
    cardId: 'q1',
    nextReviewAt: at,
    easeFactor: 2.5,
    repetitions: 0,
    interval: 1,
    lapseCount: 0,
  };

  it('applies the same owner and deletion checks for the badge and due list before limiting', async () => {
    const where = jest.fn()
      .mockResolvedValueOnce([{ due: 2 }])
      .mockReturnValueOnce({ orderBy: () => [{ card: current }] });
    const innerJoin = jest.fn(() => ({ where }));
    (getDatabase as jest.Mock).mockReturnValue({
      select: () => ({ from: () => ({ innerJoin }) }),
    });
    const service = new SpacedRepetitionService();
    expect(await service.dueCount('owner')).toBe(2);
    expect(await service.getDueCards('owner')).toEqual([current]);
    expect(innerJoin).toHaveBeenCalledTimes(2);
    for (const [condition] of where.mock.calls) {
      const query = dialect.sqlToQuery(condition.getSQL());
      expect(query.params.slice(0, 3)).toEqual(['owner', 'owner', 0]);
      expect(query.sql).toContain('deleted_at');
      expect(query.sql).toContain('next_review_at');
    }
  });

  it('fetches previews in one owner-scoped query and preserves the due order', async () => {
    const cards = ['b', 'a', 'c'].map((memoId) => ({ ...current, memoId, cardId: 'q' + memoId }));
    const where = jest.fn().mockResolvedValue([
      { memoId: 'a', content: '第二条' },
      { memoId: 'b', content: '' },
    ]);
    (getDatabase as jest.Mock).mockReturnValue({ select: () => ({ from: () => ({ where }) }) });
    const controller = new SpacedRepetitionController({
      getSettings: async () => ({ srDailyLimit: 2 }),
      getDueCards: async () => cards,
    } as never, {} as never);
    expect(await controller.getDueCards(user)).toMatchObject({
      code: 0,
      data: { totalDue: 3, dailyLimit: 2, cards: [
        { memoId: 'b', memo: { content: '' } }, { memoId: 'a', memo: { content: '第二条' } },
      ] },
    });
    expect(where).toHaveBeenCalledTimes(1);
    const query = dialect.sqlToQuery(where.mock.calls[0][0].getSQL());
    expect(query.params).toEqual(['owner', 0, 'b', 'a']);
  });

  it('rejects a stale schedule before scoring and accepts legacy clients', async () => {
    const update = jest.fn().mockResolvedValue(current);
    const service = {
      getCardById: async () => current,
      calculateNextReview: () => current,
      updateCardAfterReview: update,
    };
    const controller = new SpacedRepetitionController(service as never, {} as never);
    expect(
      await controller.reviewCard(
        'q1',
        { quality: 'forgot', expectedNextReviewAt: new Date(0).toISOString() },
        user
      )
    ).toMatchObject({ code: 409 });
    expect(update).not.toHaveBeenCalled();
    expect(await controller.reviewCard('q1', { quality: 'remembered' }, user)).toMatchObject({
      code: 0,
    });
    expect(update).toHaveBeenCalledWith('q1', 'owner', expect.any(Object), at);
  });

  it('guards the UPDATE itself even if the concurrent score arrived after the read', async () => {
    const where = jest.fn().mockResolvedValue([{ affectedRows: 0 }]);
    (getDatabase as jest.Mock).mockReturnValue({ update: () => ({ set: () => ({ where }) }) });
    const service = new SpacedRepetitionService();
    const result = await service.updateCardAfterReview(
      'q1',
      'owner',
      { ...current, lastReviewAt: new Date() },
      at
    );
    expect(result).toBeNull();
    const query = dialect.sqlToQuery(where.mock.calls[0][0].getSQL());
    expect(query.sql).toContain('next_review_at');
    expect(query.params).toEqual(['q1', 'owner', '2026-12-29 00:00:00.123']);
  });
});
