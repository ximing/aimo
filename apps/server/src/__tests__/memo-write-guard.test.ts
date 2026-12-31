import { connect } from '@lancedb/lancedb';
import { MySqlDialect } from 'drizzle-orm/mysql-core';

import { AttachmentV1Controller } from '../controllers/v1/attachment.controller.js';
import { MemoV1Controller } from '../controllers/v1/memo.controller.js';
import { getDatabase } from '../db/connection.js';
import { memosSchema } from '../models/db/schema.js';
import { AttachmentService } from '../services/attachment.service.js';
import { MemoRelationService } from '../services/memo-relation.service.js';
import { MemoService } from '../services/memo.service.js';
import { UnifiedStorageAdapterFactory } from '../sources/unified-storage-adapter/index.js';
import {
  requestResourceId,
  validClientRequestId,
  WriteConflictError,
} from '../utils/write-guard.js';

import type { UserInfoDto } from '@aimo/dto';
import type { Request, Response } from 'express';

jest.mock('../db/connection.js', () => ({ getDatabase: jest.fn() }));
jest.mock('../utils/logger.js', () => ({
  logger: { error: jest.fn(), warn: jest.fn(), info: jest.fn() },
}));
jest.mock('../config/config.js', () => ({
  config: {
    openai: { embeddingDimensions: 2 },
    attachment: { storageType: 'local', blockedMimeTypes: [] },
  },
}));
jest.mock('multer', () =>
  Object.assign(
    () => ({ single: () => (_req: Request, _res: Response, next: () => void) => next() }),
    { memoryStorage: () => ({}) }
  )
);
jest.mock('../services/avatar.service.js', () => ({ AvatarService: class {} }));
jest.mock('../services/user.service.js', () => ({ UserService: class {} }));
jest.mock('../services/embedding.service.js', () => ({ EmbeddingService: class {} }));
jest.mock('../services/multimodal-embedding.service.js', () => ({
  MultimodalEmbeddingService: class {},
}));
jest.mock('../services/spaced-repetition.service.js', () => ({
  SpacedRepetitionService: class {},
}));
jest.mock('../sources/lancedb.js', () => ({ LanceDbService: class {} }));
jest.mock('../sources/unified-storage-adapter/index.js', () => ({
  UnifiedStorageAdapterFactory: { createAttachmentAdapter: jest.fn() },
}));
jest.mock('nanoid', () => {
  let counter = 0;
  return { nanoid: () => String(++counter), customAlphabet: () => () => String(++counter) };
});

const dialect = new MySqlDialect();
const user = { uid: 'owner' } as UserInfoDto;
const key = 'draft-1';
const memoId = requestResourceId('m', user.uid, key);
const date = new Date('2026-01-02T03:04:05.123Z');
const memo = {
  uid: user.uid,
  memoId,
  content: 'first',
  type: 'text',
  createdAt: date,
  updatedAt: date,
  deletedAt: 0,
  isPublic: false,
};

function fixture() {
  const response = { status: jest.fn().mockReturnThis(), json: jest.fn().mockReturnThis() };
  const res = response as unknown as Response;
  const select = jest.fn();
  const insert = jest.fn();
  const update = jest.fn().mockResolvedValue([{ affectedRows: 1 }]);
  const set = jest.fn(() => ({ where: update }));
  const tx = { update: () => ({ set }), insert: () => ({ values: insert }) };
  const db = {
    ...tx,
    transaction: (fn: (tx: unknown) => Promise<unknown>) => fn(tx),
    select: () => ({
      from: () => ({
        where: (condition: any) => ({
          limit: () => select(dialect.sqlToQuery(condition.getSQL())),
        }),
      }),
    }),
  };
  (getDatabase as jest.Mock).mockReturnValue(db);
  const table = { add: jest.fn(), update: jest.fn() };
  const lance = { openTable: jest.fn().mockResolvedValue(table) };
  const vector = { generateEmbedding: jest.fn().mockResolvedValue([]) };
  const relations = {
    replaceRelations: jest.fn(),
    getRelatedMemosBatch: jest.fn().mockResolvedValue(new Map()),
  };
  const tags = {
    resolveTagNamesToIds: jest.fn().mockResolvedValue(['tag']),
    getTagsByIds: jest.fn().mockResolvedValue([]),
    incrementUsageCount: jest.fn(),
  };
  const cards = {
    createCardIfEligible: jest.fn().mockResolvedValue(undefined),
    reevaluateCard: jest.fn().mockResolvedValue(undefined),
  };
  const storage = { uploadFile: jest.fn(), deleteFile: jest.fn() };
  (UnifiedStorageAdapterFactory.createAttachmentAdapter as jest.Mock).mockReturnValue(storage);
  const files = new AttachmentService({} as any, lance as any);
  const service = new MemoService(
    vector as any,
    files,
    relations as any,
    tags as any,
    cards as any,
    lance as any
  );
  const controller = new MemoV1Controller(service, relations as any, {} as any, {} as any);
  return {
    select,
    insert,
    update,
    set,
    tx,
    table,
    vector,
    relations,
    tags,
    cards,
    files,
    storage,
    res,
    response,
    controller,
  };
}

function expectConflict(response: ReturnType<typeof fixture>['response']) {
  expect(response.status).toHaveBeenCalledWith(409);
  expect(response.json).toHaveBeenCalledWith(expect.objectContaining({ code: 409, data: null }));
}

describe('memo write concurrency', () => {
  it('scopes request IDs by owner and operation and retains the normal ID shape', () => {
    expect(memoId).toMatch(/^m[a-z0-9]{23}$/);
    expect(memoId).toBe(requestResourceId('m', user.uid, key));
    expect(memoId).not.toBe(requestResourceId('m', 'other', key));
    expect(memoId).not.toBe(requestResourceId('f', user.uid, key));
    expect(memoId).not.toBe(requestResourceId('m', user.uid, key + '-2'));
    for (const invalid of [null, '', [], 1, 'a b', 'a'.repeat(129)]) {
      expect(validClientRequestId(invalid)).toBe(false);
    }
  });

  it('does not silently drop malformed guards', async () => {
    const f = fixture();
    const create = await f.controller.createMemo(
      { content: 'x', clientRequestId: '' },
      user,
      f.res
    );
    const update = await f.controller.updateMemo(
      memoId,
      { content: 'x', expectedUpdatedAt: 1.5 },
      user,
      f.res
    );
    expect(create).toMatchObject({ code: 2 });
    expect(update).toMatchObject({ code: 2 });
    expect(f.select).not.toHaveBeenCalled();
    expect(f.insert).not.toHaveBeenCalled();
  });

  it('returns the original memo on a sequential retry without repeating side effects', async () => {
    const f = fixture();
    const body = { content: memo.content, clientRequestId: key };
    f.select.mockResolvedValueOnce([]).mockResolvedValue([memo]);
    for (let i = 0; i < 2; i++) {
      const result = await f.controller.createMemo(body, user, f.res);
      expect(result).toMatchObject({ code: 0, data: { memo: { memoId, uid: user.uid } } });
    }
    expect(f.insert).toHaveBeenCalledTimes(1);
    expect(f.insert).toHaveBeenCalledWith(expect.objectContaining({ memoId }));
    expect(f.vector.generateEmbedding).toHaveBeenCalledTimes(1);
    expect(f.table.add).toHaveBeenCalledTimes(1);
    expect(f.cards.createCardIfEligible).toHaveBeenCalledTimes(1);
  });

  it('preserves source, optional import time, location, attachment order, tag names and relations on replay', async () => {
    const f = fixture();
    const requested = {
      content: memo.content,
      source: 'https://example.invalid/a',
      clientRequestId: key,
      createdAt: date.getTime(),
      location: { name: 'office' },
      attachments: ['attachment-2', 'attachment-1'],
      relationIds: ['other2', 'other1', 'other1'],
      tags: ['Work'],
    };
    const actual = {
      ...memo,
      source: requested.source,
      location: requested.location,
      attachments: requested.attachments,
      tagIds: ['tag'],
    };
    f.select.mockResolvedValueOnce([]).mockResolvedValue([actual]);
    jest
      .spyOn(f.files, 'getAttachmentsByIds')
      .mockImplementation(async (ids) => ids.map((attachmentId) => ({ attachmentId }) as any));
    f.tags.getTagsByIds.mockResolvedValue([{ tagId: 'tag', name: 'work' }]);
    f.relations.getRelatedMemosBatch.mockResolvedValue(new Map([[memoId, ['other1', 'other2']]]));
    const service = (f.controller as any).memoService as MemoService;
    jest
      .spyOn(service, 'getMemosByIds' as any)
      .mockResolvedValue([{ memoId: 'other1' }, { memoId: 'other2' }]);
    for (let i = 0; i < 2; ++i) {
      expect(await f.controller.createMemo(requested, user, f.res)).toMatchObject({
        code: 0,
        data: { memo: { memoId, source: requested.source, createdAt: requested.createdAt } },
      });
    }
    expect(f.insert).toHaveBeenCalledTimes(1);
    expect(f.relations.replaceRelations).toHaveBeenCalledTimes(1);
    for (const change of [
      { source: 'https://example.invalid/b' },
      { relationIds: ['other1'] },
      { createdAt: requested.createdAt + 1 },
      { attachments: [...requested.attachments].reverse() },
    ]) {
      await f.controller.createMemo({ ...requested, ...change }, user, f.res);
    }
    expect(f.response.status).toHaveBeenCalledTimes(4);
    expectConflict(f.response);
  });

  it('preserves independent legacy creates without a key', async () => {
    const f = fixture();
    f.select.mockImplementation(({ params }) => [{ ...memo, memoId: params[0] }]);
    for (let i = 0; i < 2; i++) {
      const result = await f.controller.createMemo({ content: memo.content }, user, f.res);
      expect(result).toMatchObject({ code: 0 });
    }
    expect(f.insert).toHaveBeenCalledTimes(2);
    expect(f.insert.mock.calls[0][0].memoId).not.toBe(f.insert.mock.calls[1][0].memoId);
  });

  it('reads the winning memo after a duplicate primary key race', async () => {
    const f = fixture();
    f.select.mockResolvedValueOnce([]).mockResolvedValue([memo]);
    f.insert.mockRejectedValue({ cause: { code: 'ER_DUP_ENTRY' } });
    const result = await f.controller.createMemo(
      { content: memo.content, clientRequestId: key },
      user,
      f.res
    );
    expect(result).toMatchObject({ code: 0, data: { memo: { memoId } } });
    expect(f.select.mock.calls[1][0].params).toEqual([memoId, user.uid, 0]);
    expect(f.table.add).not.toHaveBeenCalled();
    expect(f.cards.createCardIfEligible).not.toHaveBeenCalled();
  });

  it.each([{ deletedAt: 99 }, { content: 'changed' }, { uid: 'other' }, { isPublic: true }])(
    'rejects deleted, changed or foreign resources on replay %#',
    async (change) => {
      const f = fixture();
      f.select.mockResolvedValue([{ ...memo, ...change }]);
      await f.controller.createMemo({ content: memo.content, clientRequestId: key }, user, f.res);
      expectConflict(f.response);
      expect(f.vector.generateEmbedding).not.toHaveBeenCalled();
      expect(f.insert).not.toHaveBeenCalled();
    }
  );

  it('rejects an already stale or deleted memo before embedding', async () => {
    const f = fixture();
    f.select.mockResolvedValueOnce([memo]).mockResolvedValueOnce([]);
    for (let i = 0; i < 2; i++) {
      await f.controller.updateMemo(memoId, { content: 'mine', expectedUpdatedAt: 0 }, user, f.res);
    }
    expect(f.response.status).toHaveBeenCalledTimes(2);
    expectConflict(f.response);
    expect(f.vector.generateEmbedding).not.toHaveBeenCalled();
  });

  it('checks the version in SQL and stops all follow-up writes when the preflight becomes stale', async () => {
    const f = fixture();
    f.select.mockResolvedValue([memo]);
    f.update.mockResolvedValue([{ affectedRows: 0 }]);
    await f.controller.updateMemo(
      memoId,
      {
        content: 'mine',
        expectedUpdatedAt: date.getTime(),
        tagIds: ['tag'],
        relationIds: ['target'],
      },
      user,
      f.res
    );
    expectConflict(f.response);
    const query = dialect.sqlToQuery(f.update.mock.calls[0][0].getSQL());
    expect(query.sql).toContain('`updated_at` = ?');
    expect(query.params).toEqual([memoId, user.uid, 0, '2026-01-02 03:04:05.123']);
    expect(f.update).toHaveBeenCalledTimes(1);
    expect(f.table.update).not.toHaveBeenCalled();
    expect(f.tags.incrementUsageCount).not.toHaveBeenCalled();
    expect(f.relations.replaceRelations).not.toHaveBeenCalled();
    expect(f.cards.reevaluateCard).not.toHaveBeenCalled();
  });

  it('advances same-ms writes and commits tags, location and relations with the edit', async () => {
    const f = fixture();
    f.select.mockResolvedValue([memo]);
    const clock = jest.spyOn(Date, 'now').mockReturnValue(date.getTime());
    try {
      const result = await f.controller.updateMemo(
        memoId,
        {
          content: 'mine',
          expectedUpdatedAt: date.getTime(),
          tags: ['tag'],
          relationIds: ['target'],
          location: { name: 'here' },
        },
        user,
        f.res
      );
      expect(result).toMatchObject({ code: 0, data: { memo: { updatedAt: date.getTime() + 1 } } });
      expect(f.set).toHaveBeenCalledWith(
        expect.objectContaining({
          tagIds: ['tag'],
          locationName: 'here',
          updatedAt: new Date(date.getTime() + 1),
        })
      );
      expect(f.update).toHaveBeenCalledTimes(1);
      expect(f.relations.replaceRelations).toHaveBeenCalledWith(user.uid, memoId, ['target'], f.tx);
    } finally {
      clock.mockRestore();
    }
  });

  it('applies a newer vector mirror update but rejects a delayed older write on real LanceDB', async () => {
    const f = fixture();
    // A previous MySQL write has not reached the vector index yet.
    f.select.mockResolvedValue([{ ...memo, tagIds: ['prior'], categoryId: 'category' }]);
    f.vector.generateEmbedding.mockResolvedValue([0.25, 0.75]);
    const version = date.getTime();
    const clock = jest.spyOn(Date, 'now').mockReturnValue(version);
    try {
      await f.controller.updateMemo(
        memoId,
        { content: 'fresh', expectedUpdatedAt: version },
        user,
        f.res
      );
    } finally {
      clock.mockRestore();
    }
    const change = f.table.update.mock.calls[0][0];
    const db = await connect('memory://');
    try {
      const table = await db.createTable(
        'guard_memos',
        [
          {
            ...memo,
            categoryId: null,
            source: null,
            location: null,
            attachments: null,
            tagIds: null,
            deletedAt: 0n,
            embedding: [0.5, 0.5],
            createdAt: version,
            updatedAt: version,
          },
        ],
        { schema: memosSchema }
      );
      expect((await table.update(change)).rowsUpdated).toBe(1);
      const [fresh] = await table.query().toArray();
      expect(fresh.updatedAt).toBe(version + 1);
      expect(Array.from(fresh.tagIds)).toEqual(['prior']);
      expect(fresh.categoryId).toBe('category');
      await table.update({ values: { updatedAt: version + 2, content: 'newer' } });
      expect((await table.update(change)).rowsUpdated).toBe(0);
      expect((await table.query().toArray())[0].content).toBe('newer');
    } finally {
      db.close();
    }
  });

  it('continues to accept a legacy edit without a version', async () => {
    const f = fixture();
    f.select.mockResolvedValue([memo]);
    const result = await f.controller.updateMemo(memoId, { content: 'legacy' }, user, f.res);
    expect(result).toMatchObject({ code: 0, data: { memo: { content: 'legacy' } } });
    expect(dialect.sqlToQuery(f.update.mock.calls[0][0].getSQL()).params).toEqual([
      memoId,
      user.uid,
      0,
    ]);
  });

  it('replaces relations in the provided transaction, including explicit clears', async () => {
    const where = jest.fn();
    const values = jest.fn();
    const tx = { delete: () => ({ where }), insert: () => ({ values }) };
    const service = new MemoRelationService();
    await service.replaceRelations(user.uid, memoId, ['target', 'target'], tx);
    expect(dialect.sqlToQuery(where.mock.calls[0][0].getSQL()).params).toEqual([
      user.uid,
      memoId,
      0,
    ]);
    expect(values).toHaveBeenCalledWith([
      expect.objectContaining({ uid: user.uid, sourceMemoId: memoId, targetMemoId: 'target' }),
    ]);
    await service.replaceRelations(user.uid, memoId, [], tx);
    expect(where).toHaveBeenCalledTimes(2);
    expect(values).toHaveBeenCalledTimes(1);
  });
});

describe('upload retries', () => {
  const input = {
    uid: user.uid,
    filename: 'photo.jpg',
    mimeType: 'image/jpeg',
    size: 3,
    buffer: Buffer.from('abc'),
    clientRequestId: 'draft-1-0',
  };

  it('forwards the multipart key and maps conflicts to HTTP and application code 409', async () => {
    const f = fixture();
    const request = {
      file: {
        buffer: input.buffer,
        originalname: input.filename,
        mimetype: input.mimeType,
        size: 3,
      },
      body: { clientRequestId: input.clientRequestId },
    } as unknown as Request;
    const controller = new AttachmentV1Controller(f.files);
    const create = jest
      .spyOn(f.files, 'createAttachment')
      .mockRejectedValue(new WriteConflictError());
    await controller.uploadAttachment(request, user, f.res);
    expect(create).toHaveBeenCalledWith(expect.objectContaining(input));
    expectConflict(f.response);
    request.body.clientRequestId = ['bad', 'key'];
    const invalid = await controller.uploadAttachment(request, user, f.res);
    expect(invalid).toMatchObject({ code: 2 });
    expect(create).toHaveBeenCalledTimes(1);
  });

  it('replays only the same bytes, for the same owner and a live record', async () => {
    const f = fixture();
    let row: any;
    f.select.mockImplementation(() => (row ? [row] : []));
    f.insert.mockImplementation((values) => {
      row = { ...values, deletedAt: 0 };
    });
    const created = await f.files.createAttachment(input);
    expect((await f.files.createAttachment(input)).attachmentId).toBe(created.attachmentId);
    await expect(
      f.files.createAttachment({ ...input, buffer: Buffer.from('def') })
    ).rejects.toThrow(WriteConflictError);
    row.deletedAt = 10;
    await expect(f.files.createAttachment(input)).rejects.toThrow(WriteConflictError);
    row.deletedAt = 0;
    row.uid = 'other';
    await expect(f.files.createAttachment(input)).rejects.toThrow(WriteConflictError);
    expect(f.storage.uploadFile).toHaveBeenCalledTimes(1);
    expect(f.table.add).toHaveBeenCalledTimes(1);
  });

  it('concurrent retries upload distinct objects, keep only the winner and index once', async () => {
    const f = fixture();
    let row: any;
    f.select.mockImplementation(() => (row ? [row] : []));
    f.insert.mockImplementation((values) => {
      if (row) throw { cause: { errno: 1062 } };
      row = { ...values, deletedAt: 0 };
    });
    const [first, second] = await Promise.all([
      f.files.createAttachment(input),
      f.files.createAttachment(input),
    ]);
    expect(first.attachmentId).toBe(second.attachmentId);
    expect(first.url).toBe(second.url);
    const paths = f.storage.uploadFile.mock.calls.map(([path]) => path);
    expect(new Set(paths).size).toBe(2);
    expect(f.storage.deleteFile).toHaveBeenCalledTimes(1);
    expect(f.storage.deleteFile).toHaveBeenCalledWith(paths.find((path) => path !== first.url));
    expect(f.table.add).toHaveBeenCalledTimes(1);
  });
});

describe('attachment-only memos', () => {
  it('keeps the content empty, indexes the filename and supports metadata-only edits', async () => {
    const f = fixture();
    const item = { ...memo, content: '', attachments: ['file'] };
    f.select.mockResolvedValue([item]);
    const files = jest.spyOn(f.files, 'getAttachmentsByIds').mockResolvedValue([
      { attachmentId: 'file', filename: '白板.png', type: 'image/png', size: 42, createdAt: 1, url: '/test' },
    ]);
    const result = await f.controller.createMemo({ content: ' ', attachments: ['file'] }, user, f.res);
    expect(result).toMatchObject({ code: 0, data: { memo: { content: '' } } });
    expect(f.insert.mock.calls[0][0].content).toBe('');
    expect(files).toHaveBeenCalledWith(['file'], user.uid);
    expect(f.vector.generateEmbedding).toHaveBeenCalledWith('白板.png');
    const edit = await f.controller.updateMemo(memoId, { content: '', isPublic: false }, user, f.res);
    expect(edit).toMatchObject({ code: 0, data: { memo: { content: '' } } });
    expect((f.set.mock.calls as unknown[][])[0][0]).not.toHaveProperty('attachments');
  });

  it('rejects blank notes, unknown files and removal of the final attachment before writing', async () => {
    const f = fixture();
    f.select.mockResolvedValue([{ ...memo, attachments: ['file'] }]);
    jest.spyOn(f.files, 'getAttachmentsByIds').mockResolvedValue([]);
    for (const attachments of [[], ['missing']]) {
      const body = { content: '  ', attachments };
      expect(await f.controller.createMemo(body, user, f.res)).not.toMatchObject({ code: 0 });
      expect(await f.controller.updateMemo(memoId, body, user, f.res)).not.toMatchObject({ code: 0 });
    }
    expect(f.vector.generateEmbedding).not.toHaveBeenCalled();
    expect(f.insert).not.toHaveBeenCalled();
    expect(f.update).not.toHaveBeenCalled();
  });
});
