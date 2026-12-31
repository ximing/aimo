import { createHash } from 'node:crypto';

import type { CreateMemoDto, MemoWithAttachmentsDto } from '@aimo/dto';

export class WriteConflictError extends Error {}

export function validClientRequestId(value: unknown): value is string {
  return typeof value === 'string' && /^[a-zA-Z0-9_.:-]{1,128}$/.test(value);
}

// Keep the existing 24-character ID format. MySQL's primary key arbitrates concurrent
// requests, including requests arriving on different servers. Never use a raw client ID.
export function requestResourceId(kind: 'm' | 'f', uid: string, requestId: string): string {
  const hex = createHash('sha256')
    .update(JSON.stringify([kind, uid, requestId]))
    .digest('hex');
  return (
    kind +
    BigInt('0x' + hex)
      .toString(36)
      .slice(-23)
      .padStart(23, '0')
  );
}

export function duplicateEntry(error: unknown): boolean {
  type DriverError = { code?: string; errno?: number; cause?: DriverError };
  const err = error as DriverError;
  return [err, err?.cause].some((row) => row?.code === 'ER_DUP_ENTRY' || row?.errno === 1062);
}

// Compare the persisted resource before acknowledging a replay. The caller normalizes
// geographic coordinates, and the service resolves tag names case-insensitively.
export function sameMemoCreate(memo: MemoWithAttachmentsDto, input: CreateMemoDto): boolean {
  const names = (values: string[]) => values.map((s) => s.trim().toLowerCase()).filter(Boolean);
  const same = (a: string[], b: string[]) => JSON.stringify(a) === JSON.stringify(b);
  return (
    memo.content === input.content &&
    memo.type === (input.type || 'text') &&
    memo.categoryId === (input.categoryId || undefined) &&
    memo.source === (input.source || undefined) &&
    !!memo.isPublic === !!input.isPublic &&
    (!input.createdAt || memo.createdAt === input.createdAt) &&
    (!input.updatedAt || memo.updatedAt === input.updatedAt) &&
    JSON.stringify(memo.location) === JSON.stringify(input.location) &&
    same(
      (memo.attachments ?? []).map((file) => file.attachmentId),
      input.attachments ?? []
    ) &&
    same(
      (memo.relations ?? []).map((row) => row.memoId).sort(),
      [...new Set(input.relationIds ?? [])].sort()
    ) &&
    (input.tagIds?.length
      ? same(memo.tagIds ?? [], input.tagIds)
      : same(names((memo.tags ?? []).map((tag) => tag.name)), names(input.tags ?? [])))
  );
}
