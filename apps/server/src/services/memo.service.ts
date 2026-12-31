import { Service } from 'typedi';
import { eq, and, desc, asc, sql, or, inArray, gte, lte } from 'drizzle-orm';

import { OBJECT_TYPE } from '../models/constant/type.js';
import { getDatabase } from '../db/connection.js';
import { memos, memoRelations } from '../db/schema/index.js';
import { withTransaction } from '../db/transaction.js';
import { generateTypeId } from '../utils/id.js';
import { lanceStringLiteral } from '../utils/lance-string.js';
import {
  buildLocationSearchText,
  extractLocationColumns,
  normalizeMemoLocation,
  parseStoredMemoLocation,
  serializeMemoLocation,
} from '../utils/location.js';
import { logger } from '../utils/logger.js';
import { MemoInputError } from '../utils/memo-input.js';
import { toStringList } from '../utils/arrow.js';
import {
  duplicateEntry,
  requestResourceId,
  sameMemoCreate,
  WriteConflictError,
} from '../utils/write-guard.js';

import { AttachmentService } from './attachment.service.js';
import { EmbeddingService } from './embedding.service.js';
import { MemoRelationService } from './memo-relation.service.js';
import { TagService } from './tag.service.js';
import { SpacedRepetitionService } from './spaced-repetition.service.js';
import { LanceDbService } from '../sources/lancedb.js';

import type { Memo, NewMemo } from '../db/schema/memos.js';
import type {
  MemoWithAttachmentsDto,
  PaginatedMemoWithAttachmentsDto,
  MemoListItemDto,
  PaginatedMemoListDto,
  MemoListItemWithScoreDto,
  PaginatedMemoListWithScoreDto,
  AttachmentDto,
  TagDto,
  MemoLocationDto,
  MemoActivityStatsDto,
  MemoActivityStatsItemDto,
  OnThisDayMemoDto,
  OnThisDayResponseDto,
} from '@aimo/dto';
import type { Table } from '@lancedb/lancedb';

const UNCATEGORIZED_CATEGORY_ID = '__uncategorized__';

/**
 * Service-specific options for memo search (internal use)
 */
export interface MemoSearchOptions {
  uid: string;
  page?: number;
  limit?: number;
  sortBy?: 'createdAt' | 'updatedAt';
  sortOrder?: 'asc' | 'desc';
  search?: string;
  categoryId?: string; // Filter by category ID
  tags?: string[]; // Filter by multiple tag names (AND logic)
  startDate?: Date;
  endDate?: Date;
  hasLocation?: boolean;
  location?: string;
}

/**
 * Service-specific options for vector search (internal use)
 */
export interface MemoVectorSearchOptions {
  uid: string;
  query: string;
  page?: number;
  limit?: number;
  categoryId?: string;
  startDate?: Date;
  endDate?: Date;
  hasLocation?: boolean;
  location?: string;
}

@Service()
export class MemoService {
  constructor(
    private embeddingService: EmbeddingService,
    private attachmentService: AttachmentService,
    private memoRelationService: MemoRelationService,
    private tagService: TagService,
    private spacedRepetitionService: SpacedRepetitionService,
    private lanceDbService: LanceDbService
  ) {}

  /**
   * Open memos table from LanceDB (for vector search with filtering)
   */
  private async openMemosTable(): Promise<Table> {
    return this.lanceDbService.openTable('memos');
  }

  /**
   * Enrich memo items with tag data
   * Converts tagIds to TagDto objects
   */
  private async enrichTags(uid: string, items: MemoListItemDto[]): Promise<MemoListItemDto[]> {
    try {
      // Collect all unique tag IDs from all items
      const allTagIds = new Set<string>();
      for (const item of items) {
        if (item.tagIds && item.tagIds.length > 0) {
          for (const tagId of item.tagIds) {
            allTagIds.add(tagId);
          }
        }
      }

      // If no tags to enrich, return items as-is
      if (allTagIds.size === 0) {
        return items.map((item) => ({
          ...item,
          tags: [],
        }));
      }

      // Fetch all tags in one batch
      const tagDtos = await this.tagService.getTagsByIds([...allTagIds], uid);
      const tagMap = new Map<string, TagDto>();
      for (const tag of tagDtos) {
        tagMap.set(tag.tagId, tag);
      }

      // Enrich each item with tag objects
      return items.map((item) => {
        if (!item.tagIds || item.tagIds.length === 0) {
          return {
            ...item,
            tags: [],
          };
        }

        const enrichedTags = item.tagIds
          .map((tagId) => tagMap.get(tagId))
          .filter((tag): tag is TagDto => tag !== undefined);

        return {
          ...item,
          tags: enrichedTags,
        };
      });
    } catch (error) {
      logger.error('Error enriching tags:', error);
      // Return items with empty tags if enrichment fails
      return items.map((item) => ({
        ...item,
        tags: [],
      }));
    }
  }

  private async memoFiles(uid: string, content: string, ids: string[] = []): Promise<AttachmentDto[]> {
    if (!Array.isArray(ids) || ids.some((id) => typeof id !== 'string' || !id.trim())) {
      throw new MemoInputError('无效的附件');
    }
    if (ids.length === 0) {
      if (!content.trim()) throw new MemoInputError('请输入笔记内容或添加附件');
      return [];
    }
    const files = await this.attachmentService.getAttachmentsByIds(ids, uid);
    if (files.length !== ids.length) throw new MemoInputError('附件不存在或无法访问');
    return files;
  }

  // File names are search metadata. Never write generated text into the user's note.
  private embeddingText(content: string, files: AttachmentDto[], location: string): string {
    const text = content || files.map((file) => file.filename || file.type || '附件').join(' ').slice(0, 1024);
    return location ? `${text}\n[位置: ${location}]` : text;
  }

  async createMemo(
    uid: string,
    content: string,
    type: 'text' | 'audio' | 'video' = 'text',
    attachments?: string[],
    categoryId?: string,
    relationIds?: string[],
    isPublic?: boolean,
    createdAt?: number,
    updatedAt?: number,
    tags?: string[],
    tagIds?: string[],
    source?: string,
    location?: MemoLocationDto | null,
    clientRequestId?: string
  ): Promise<MemoWithAttachmentsDto> {
    try {
      if (typeof content !== 'string') throw new MemoInputError('无效的笔记内容');
      if (!content.trim()) content = '';

      const normalizedLocation = location === undefined ? null : normalizeMemoLocation(location);
      const db = getDatabase();
      const memoId = clientRequestId
        ? requestResourceId('m', uid, clientRequestId)
        : generateTypeId(OBJECT_TYPE.MEMO);
      const replay = async () => {
        const existing = await this.getMemoById(memoId, uid);
        if (
          !existing ||
          existing.uid !== uid ||
          !sameMemoCreate(existing, {
            content,
            type,
            attachments,
            categoryId,
            relationIds,
            isPublic,
            createdAt,
            updatedAt,
            tags,
            tagIds,
            source,
            location: normalizedLocation ?? undefined,
          })
        ) {
          throw new WriteConflictError();
        }
        return existing;
      };
      if (clientRequestId) {
        // Check the tombstone too, before generating embeddings or creating any tags.
        const [prior] = await db
          .select({ deletedAt: memos.deletedAt })
          .from(memos)
          .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid)))
          .limit(1);
        if (prior) {
          if (Number(prior.deletedAt) !== 0) throw new WriteConflictError();
          return replay();
        }
      }
      const locationCols = extractLocationColumns(normalizedLocation);
      const attachmentDtos = await this.memoFiles(uid, content, attachments);
      const embedding = await this.embeddingService.generateEmbedding(
        this.embeddingText(content, attachmentDtos, buildLocationSearchText(normalizedLocation))
      );

      // Resolve tag names to tag IDs if tagIds not provided
      let resolvedTagIds: string[] = [];

      if (tagIds && tagIds.length > 0) {
        resolvedTagIds = tagIds;
      } else if (tags && tags.length > 0) {
        resolvedTagIds = await this.tagService.resolveTagNamesToIds(tags, uid);
      }

      const now = Date.now();
      try {
        await db.transaction(async (tx: typeof db) => {
          // Insert scalar data into MySQL
          await tx.insert(memos).values({
            memoId,
            uid,
            categoryId: categoryId || null,
            content,
            type,
            source: source || null,
            location: normalizedLocation,
            locationName: locationCols.locationName,
            locationCity: locationCols.locationCity,
            locationLat: locationCols.locationLat,
            locationLng: locationCols.locationLng,
            attachments: attachments && attachments.length > 0 ? attachments : null,
            tagIds: resolvedTagIds.length > 0 ? resolvedTagIds : null,
            isPublic: isPublic || false,
            createdAt: createdAt ? new Date(createdAt) : new Date(now),
            updatedAt: updatedAt ? new Date(updatedAt) : new Date(now),
          });

          if (relationIds?.length) {
            await this.memoRelationService.replaceRelations(uid, memoId, relationIds, tx);
          }
        });
      } catch (error) {
        // A concurrent insert may have won since the preflight read.
        if (clientRequestId && duplicateEntry(error)) return replay();
        throw error;
      }

      // Insert complete record (scalar + vector) into LanceDB memos table (outside transaction)
      const memosTable = await this.openMemosTable();
      const embeddingArray = Array.isArray(embedding) ? embedding : [...(embedding || [])];

      await memosTable.add([
        {
          memoId,
          uid,
          categoryId: categoryId || null,
          content,
          type: type || 'text',
          source: source || null,
          location: serializeMemoLocation(normalizedLocation),
          attachments: attachments || null,
          tagIds: resolvedTagIds.length > 0 ? resolvedTagIds : null,
          isPublic: isPublic || false,
          deletedAt: 0n, // soft delete: 0 = not deleted
          embedding: embeddingArray,
          createdAt: createdAt || now,
          updatedAt: updatedAt || now,
        } as unknown as Record<string, unknown>,
      ]);

      logger.info('Memo complete record inserted into LanceDB:', { memoId });

      // Increment usage count for each tag
      for (const tagId of resolvedTagIds) {
        try {
          await this.tagService.incrementUsageCount(tagId, uid);
        } catch (error) {
          logger.warn(`Failed to increment usage count for tag ${tagId}:`, error);
        }
      }

      // Get tag DTOs for response
      const tagDtos: TagDto[] =
        resolvedTagIds.length > 0 ? await this.tagService.getTagsByIds(resolvedTagIds, uid) : [];

      // Fetch the created record from MySQL
      const results = await db
        .select()
        .from(memos)
        .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid), eq(memos.deletedAt, 0)))
        .limit(1);

      const record = results[0];
      if (!record || record.uid !== uid) throw new WriteConflictError();

      // Create SR card if eligible (fire-and-forget, non-critical)
      this.spacedRepetitionService.createCardIfEligible(uid, memoId).catch((error) => {
        logger.warn('Failed to create SR card for memo:', { memoId, error });
      });

      return {
        memoId: record.memoId,
        uid: record.uid,
        content: record.content,
        type: (record.type as 'text' | 'audio' | 'video') || 'text',
        categoryId: record.categoryId || undefined,
        source: record.source || undefined,
        location: parseStoredMemoLocation(record.location),
        attachments: attachmentDtos,
        tags: tagDtos,
        isPublic: record.isPublic,
        createdAt: record.createdAt.getTime(),
        updatedAt: record.updatedAt.getTime(),
      };
    } catch (error) {
      if (!(error instanceof WriteConflictError)) logger.error('Error creating memo:', error);
      throw error;
    }
  }

  /**
   * Get memos for a user with pagination and filters
   */
  async getMemos(options: MemoSearchOptions): Promise<PaginatedMemoListDto> {
    try {
      const {
        uid,
        page = 1,
        limit = 10,
        sortBy = 'createdAt',
        sortOrder = 'desc',
        search,
        categoryId,
        tags,
        startDate,
        endDate,
        hasLocation,
        location: locationFilter,
      } = options;

      const db = getDatabase();

      // Resolve tag names to tag IDs for filtering
      let tagIdsToFilter: string[] | undefined;
      if (tags && tags.length > 0) {
        const resolvedTagIds = await this.tagService.resolveTagNamesToIds(tags, uid);
        tagIdsToFilter = [...new Set(resolvedTagIds)];
      }

      // Build filter conditions
      const conditions: any[] = [eq(memos.uid, uid), eq(memos.deletedAt, 0)];

      const isUncategorizedFilter = categoryId === UNCATEGORIZED_CATEGORY_ID;

      // Add category filter
      if (categoryId && !isUncategorizedFilter) {
        conditions.push(eq(memos.categoryId, categoryId));
      } else if (isUncategorizedFilter) {
        conditions.push(sql`${memos.categoryId} IS NULL`);
      }

      // Add search filter (matches memo content as well as location name/city/address)
      if (search && search.trim().length > 0) {
        const pattern = `%${search.trim()}%`;
        conditions.push(
          or(
            sql`${memos.content} LIKE ${pattern}`,
            sql`${memos.locationName} LIKE ${pattern}`,
            sql`${memos.locationCity} LIKE ${pattern}`,
            sql`JSON_UNQUOTE(JSON_EXTRACT(${memos.location}, '$.address')) LIKE ${pattern}`
          )
        );
      }

      // Filter by location presence
      if (hasLocation === true) {
        conditions.push(sql`${memos.location} IS NOT NULL`);
      }

      // Filter by location keyword
      if (locationFilter && locationFilter.trim().length > 0) {
        const locPattern = `%${locationFilter.trim()}%`;
        conditions.push(
          or(
            sql`${memos.locationName} LIKE ${locPattern}`,
            sql`${memos.locationCity} LIKE ${locPattern}`,
            sql`JSON_UNQUOTE(JSON_EXTRACT(${memos.location}, '$.address')) LIKE ${locPattern}`
          )
        );
      }

      // Add date range filters
      if (startDate && !isNaN(startDate.getTime())) {
        conditions.push(gte(memos.createdAt, startDate));
      }
      if (endDate && !isNaN(endDate.getTime())) {
        conditions.push(lte(memos.createdAt, endDate));
      }

      // Add tag filters in SQL so count and pagination stay consistent across pages
      if (tagIdsToFilter && tagIdsToFilter.length > 0) {
        for (const tagId of tagIdsToFilter) {
          conditions.push(
            sql`JSON_CONTAINS(COALESCE(${memos.tagIds}, JSON_ARRAY()), JSON_QUOTE(${tagId}))`
          );
        }
      }

      // Get total count
      const countQuery = db
        .select({ count: sql<number>`count(*)` })
        .from(memos)
        .where(and(...conditions));

      const countResult = await countQuery;
      const total = countResult[0]?.count || 0;

      // Get paginated results
      const offset = (page - 1) * limit;
      const sortColumn = sortBy === 'createdAt' ? memos.createdAt : memos.updatedAt;
      const sortDirection = sortOrder === 'asc' ? asc(sortColumn) : desc(sortColumn);

      const query = db
        .select()
        .from(memos)
        .where(and(...conditions))
        .orderBy(sortDirection)
        .limit(limit)
        .offset(offset);

      const results = await query;

      // Convert to DTOs
      const items: MemoListItemDto[] = [];
      for (const memo of results) {
        const attachmentIds = memo.attachments || [];
        const attachmentDtos: AttachmentDto[] =
          attachmentIds.length > 0
            ? await this.attachmentService.getAttachmentsByIds(attachmentIds, uid)
            : [];

        items.push({
          memoId: memo.memoId,
          uid: memo.uid,
          content: memo.content,
          type: (memo.type as 'text' | 'audio' | 'video') || 'text',
          categoryId: memo.categoryId || undefined,
          attachments: attachmentDtos,
          tagIds: memo.tagIds || [],
          isPublic: memo.isPublic,
          createdAt: memo.createdAt.getTime(),
          updatedAt: memo.updatedAt.getTime(),
          source: memo.source || undefined,
          location: parseStoredMemoLocation(memo.location),
        });
      }

      // Enrich items with tags
      const itemsWithTags = await this.enrichTags(uid, items);

      // Enrich items with relations
      const enrichedItems = await this.enrichMemosWithRelations(uid, itemsWithTags);

      return {
        items: enrichedItems,
        pagination: {
          total,
          page,
          limit,
          totalPages: Math.ceil(total / limit),
        },
      };
    } catch (error) {
      logger.error('Error getting memos:', error);
      throw error;
    }
  }

  /**
   * Get trash memos (deleted memos) for a user
   */
  async getTrashMemos(options: {
    uid: string;
    page?: number;
    limit?: number;
    sortBy?: 'deletedAt_desc' | 'deletedAt_asc';
    keyword?: string;
    startDate?: Date;
    endDate?: Date;
  }): Promise<{
    list: MemoListItemDto[];
    pagination: {
      total: number;
      page: number;
      limit: number;
      totalPages: number;
    };
  }> {
    try {
      const {
        uid,
        page = 1,
        limit = 20,
        sortBy = 'deletedAt_desc',
        keyword,
        startDate,
        endDate,
      } = options;

      const db = getDatabase();

      // Build filter conditions: deletedAt > 0
      const conditions: any[] = [eq(memos.uid, uid), sql`${memos.deletedAt} > 0`];

      // Add keyword filter
      if (keyword && keyword.trim().length > 0) {
        conditions.push(sql`${memos.content} LIKE ${`%${keyword}%`}`);
      }

      // Add date range filters (on deletedAt)
      if (startDate && !isNaN(startDate.getTime())) {
        conditions.push(sql`${memos.deletedAt} >= ${BigInt(startDate.getTime())}`);
      }
      if (endDate && !isNaN(endDate.getTime())) {
        conditions.push(sql`${memos.deletedAt} <= ${BigInt(endDate.getTime())}`);
      }

      // Get total count
      const countQuery = db
        .select({ count: sql<number>`count(*)` })
        .from(memos)
        .where(and(...conditions));

      const countResult = await countQuery;
      const total = countResult[0]?.count || 0;

      // Get paginated results
      const offset = (page - 1) * limit;
      const sortDirection =
        sortBy === 'deletedAt_asc' ? asc(memos.deletedAt) : desc(memos.deletedAt);

      let query = db
        .select()
        .from(memos)
        .where(and(...conditions))
        .orderBy(sortDirection)
        .limit(limit)
        .offset(offset);

      const results = await query;

      // Convert to DTOs
      const list: MemoListItemDto[] = [];
      for (const memo of results) {
        const attachmentIds = memo.attachments || [];
        const attachmentDtos: AttachmentDto[] =
          attachmentIds.length > 0
            ? await this.attachmentService.getAttachmentsByIds(attachmentIds, uid)
            : [];

        list.push({
          memoId: memo.memoId,
          uid: memo.uid,
          content: memo.content,
          type: (memo.type as 'text' | 'audio' | 'video') || 'text',
          categoryId: memo.categoryId || undefined,
          attachments: attachmentDtos,
          tagIds: memo.tagIds || [],
          isPublic: memo.isPublic,
          createdAt: memo.createdAt.getTime(),
          updatedAt: memo.updatedAt.getTime(),
          deletedAt: Number(memo.deletedAt),
          source: memo.source || undefined,
          location: parseStoredMemoLocation(memo.location),
        });
      }

      // Enrich items with tags
      const itemsWithTags = await this.enrichTags(uid, list);

      return {
        list: itemsWithTags,
        pagination: {
          total,
          page,
          limit,
          totalPages: Math.ceil(total / limit),
        },
      };
    } catch (error) {
      logger.error('Error getting trash memos:', error);
      throw error;
    }
  }

  /**
   * Restore a memo from trash (set deletedAt to 0)
   * @returns 'not_found' if memo doesn't exist or doesn't belong to user
   * @returns 'not_deleted' if memo is not in trash
   * @returns 'success' if restore was successful
   */
  async restoreMemo(memoId: string, uid: string): Promise<'not_found' | 'not_deleted' | 'success'> {
    try {
      const db = getDatabase();

      // First, check if the memo exists and belongs to the user
      const existingMemo = await db
        .select()
        .from(memos)
        .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid)))
        .limit(1);

      if (existingMemo.length === 0) {
        return 'not_found';
      }

      const memo = existingMemo[0];

      // Check if the memo is actually deleted
      if (memo.deletedAt === 0n) {
        return 'not_deleted';
      }

      // Restore memo in MySQL (set deletedAt to 0)
      await withTransaction(async (tx) => {
        await tx
          .update(memos)
          .set({ deletedAt: 0n })
          .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid)));

        // Restore memo_relations where both memos are now not deleted
        await this.memoRelationService.restoreRelationsByMemo(uid, memoId, tx);

        logger.info('Memo restored in MySQL:', { memoId, uid });
      });

      // Restore memo in LanceDB
      const memosTable = await this.openMemosTable();
      await memosTable.update({
        where: `memoId = ${lanceStringLiteral(memoId)}`,
        values: { deletedAt: 0 },
      });

      logger.info('Memo restored in LanceDB:', { memoId });

      return 'success';
    } catch (error) {
      logger.error('Error restoring memo:', error);
      throw error;
    }
  }

  /**
   * Permanently delete a memo from trash
   * @returns 'not_found' if memo doesn't exist or doesn't belong to user
   * @returns 'not_deleted' if memo is not in trash
   * @returns 'success' if deletion was successful
   */
  async permanentlyDeleteMemo(
    memoId: string,
    uid: string
  ): Promise<'not_found' | 'not_deleted' | 'success'> {
    try {
      const db = getDatabase();

      // First, check if the memo exists and belongs to the user
      const existingMemo = await db
        .select()
        .from(memos)
        .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid)))
        .limit(1);

      if (existingMemo.length === 0) {
        return 'not_found';
      }

      const memo = existingMemo[0];

      // Check if the memo is actually deleted
      if (memo.deletedAt === 0n) {
        return 'not_deleted';
      }

      // Delete attachments from storage first
      if (memo.attachments && memo.attachments.length > 0) {
        for (const attachmentId of memo.attachments) {
          try {
            await this.attachmentService.deleteAttachment(attachmentId, uid);
          } catch (error) {
            logger.warn('Failed to delete attachment during memo permanent delete:', {
              attachmentId,
              memoId,
              error,
            });
          }
        }
      }

      // Use transaction for physical deletion
      await withTransaction(async (tx) => {
        // Physically delete memo_relations involving this memo
        await tx
          .delete(memoRelations)
          .where(
            and(
              eq(memoRelations.uid, uid),
              or(eq(memoRelations.sourceMemoId, memoId), eq(memoRelations.targetMemoId, memoId))
            )
          );

        // Physically delete the memo
        await tx.delete(memos).where(and(eq(memos.memoId, memoId), eq(memos.uid, uid)));

        logger.info('Memo permanently deleted from MySQL:', { memoId, uid });
      });

      // Physically delete from LanceDB
      const memosTable = await this.openMemosTable();
      await memosTable.delete(`memoId = ${lanceStringLiteral(memoId)}`);

      logger.info('Memo permanently deleted from LanceDB:', { memoId });

      return 'success';
    } catch (error) {
      logger.error('Error permanently deleting memo:', error);
      throw error;
    }
  }

  /**
   * Get new memos created/updated after a reference memo
   * Used for polling to detect new memos
   */
  async getNewMemosAfter(
    uid: string,
    latestMemoId: string,
    sortBy: 'createdAt' | 'updatedAt'
  ): Promise<MemoListItemDto[]> {
    try {
      const db = getDatabase();

      // First, get the reference memo to get its timestamp
      const referenceMemo = await db
        .select()
        .from(memos)
        .where(and(eq(memos.memoId, latestMemoId), eq(memos.uid, uid), eq(memos.deletedAt, 0)))
        .limit(1);

      // If reference memo not found, return empty array
      if (referenceMemo.length === 0) {
        return [];
      }

      const referenceTimestamp =
        sortBy === 'createdAt' ? referenceMemo[0].createdAt : referenceMemo[0].updatedAt;

      // Query for memos with timestamp greater than reference
      const sortColumn = sortBy === 'createdAt' ? memos.createdAt : memos.updatedAt;

      const results = await db
        .select()
        .from(memos)
        .where(
          and(
            eq(memos.uid, uid),
            eq(memos.deletedAt, 0),
            sql`${sortColumn} > ${referenceTimestamp}`
          )
        )
        .orderBy(desc(sortColumn))
        .limit(50);

      // Convert to DTOs
      const items: MemoListItemDto[] = [];
      for (const memo of results) {
        const attachmentIds = memo.attachments || [];
        const attachmentDtos: AttachmentDto[] =
          attachmentIds.length > 0
            ? await this.attachmentService.getAttachmentsByIds(attachmentIds, uid)
            : [];

        items.push({
          memoId: memo.memoId,
          uid: memo.uid,
          content: memo.content,
          type: (memo.type as 'text' | 'audio' | 'video') || 'text',
          categoryId: memo.categoryId || undefined,
          attachments: attachmentDtos,
          tagIds: memo.tagIds || [],
          isPublic: memo.isPublic,
          createdAt: memo.createdAt.getTime(),
          updatedAt: memo.updatedAt.getTime(),
          source: memo.source || undefined,
          location: parseStoredMemoLocation(memo.location),
        });
      }

      // Enrich items with tags
      const itemsWithTags = await this.enrichTags(uid, items);

      // Enrich items with relations
      const enrichedItems = await this.enrichMemosWithRelations(uid, itemsWithTags);

      return enrichedItems;
    } catch (error) {
      logger.error('Error getting new memos after:', error);
      return [];
    }
  }

  /**
   * Get a single memo by ID
   */
  async getMemoById(memoId: string, uid: string): Promise<MemoWithAttachmentsDto | null> {
    try {
      const db = getDatabase();

      const results = await db
        .select()
        .from(memos)
        .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid), eq(memos.deletedAt, 0)))
        .limit(1);

      if (results.length === 0) {
        return null;
      }

      const memo = results[0];
      const attachmentIds = memo.attachments || [];
      const attachmentDtos: AttachmentDto[] =
        attachmentIds.length > 0
          ? await this.attachmentService.getAttachmentsByIds(attachmentIds, uid)
          : [];

      // Build base memo object with attachment DTOs
      const memoWithAttachments: MemoListItemDto = {
        memoId: memo.memoId,
        uid: memo.uid,
        content: memo.content,
        type: (memo.type as 'text' | 'audio' | 'video') || 'text',
        categoryId: memo.categoryId || undefined,
        attachments: attachmentDtos,
        tagIds: memo.tagIds || [],
        isPublic: memo.isPublic,
        createdAt: memo.createdAt.getTime(),
        updatedAt: memo.updatedAt.getTime(),
        source: memo.source || undefined,
        location: parseStoredMemoLocation(memo.location),
      };

      // Enrich with tags
      const itemsWithTags = await this.enrichTags(uid, [memoWithAttachments]);

      // Enrich with relations
      const enrichedItems = await this.enrichMemosWithRelations(uid, itemsWithTags);

      return {
        ...enrichedItems[0],
      } as MemoWithAttachmentsDto;
    } catch (error) {
      logger.error('Error getting memo by ID:', error);
      throw error;
    }
  }

  /**
   * Update a memo
   */
  async updateMemo(
    memoId: string,
    uid: string,
    content: string,
    type?: 'text' | 'audio' | 'video' | null,
    attachments?: string[],
    categoryId?: string | null,
    relationIds?: string[],
    isPublic?: boolean,
    tags?: string[],
    tagIds?: string[],
    source?: string,
    location?: MemoLocationDto | null,
    expectedUpdatedAt?: number
  ): Promise<MemoWithAttachmentsDto | null> {
    try {
      if (typeof content !== 'string') throw new MemoInputError('无效的笔记内容');
      if (!content.trim()) content = '';

      const db = getDatabase();

      // Find existing memo
      const results = await db
        .select()
        .from(memos)
        .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid), eq(memos.deletedAt, 0)))
        .limit(1);

      const existingMemo: Memo | undefined = results[0];
      if (
        expectedUpdatedAt !== undefined &&
        existingMemo?.updatedAt.getTime() !== expectedUpdatedAt
      ) {
        throw new WriteConflictError();
      }
      if (!existingMemo) return null;

      const normalizedLocation =
        location === undefined ? undefined : normalizeMemoLocation(location);
      const effectiveLocation =
        normalizedLocation === undefined
          ? parseStoredMemoLocation(existingMemo.location)
          : normalizedLocation;
      const finalAttachmentDtos = await this.memoFiles(
        uid, content, attachments === undefined ? existingMemo.attachments ?? [] : attachments
      );
      const embedding = await this.embeddingService.generateEmbedding(
        this.embeddingText(content, finalAttachmentDtos, buildLocationSearchText(effectiveLocation))
      );

      // Two writes in the same millisecond must still produce distinct versions.
      const now = Math.max(Date.now(), existingMemo.updatedAt.getTime() + 1);

      // Build update values
      const updateValues: Partial<typeof memos.$inferInsert> = {
        content,
        updatedAt: new Date(now),
      };

      if (type !== undefined) {
        updateValues.type = type;
      }

      if (categoryId !== undefined) {
        updateValues.categoryId = categoryId;
      }

      if (attachments !== undefined) {
        updateValues.attachments = attachments.length > 0 ? attachments : null;
      }

      if (isPublic !== undefined) {
        updateValues.isPublic = isPublic;
      }

      if (source !== undefined) {
        updateValues.source = source;
      }

      if (normalizedLocation !== undefined) {
        const locationCols = extractLocationColumns(normalizedLocation);
        updateValues.location = normalizedLocation;
        updateValues.locationName = locationCols.locationName;
        updateValues.locationCity = locationCols.locationCity;
        updateValues.locationLat = locationCols.locationLat;
        updateValues.locationLng = locationCols.locationLng;
      }

      const tagsChanged = tags !== undefined || tagIds !== undefined;
      const oldTagIds = existingMemo.tagIds || [];
      let finalTagIds = oldTagIds;
      if (tagsChanged) {
        finalTagIds = tagIds?.length
          ? tagIds
          : await this.tagService.resolveTagNamesToIds(tags ?? [], uid);
        updateValues.tagIds = finalTagIds.length ? finalTagIds : null;
      }

      // The preflight read is only a fast path. A different client may change or
      // remove the memo while embeddings are generated. Commit tags in this same
      // guarded UPDATE, never in an unconditional second write.
      const changed = await db.transaction(async (tx: typeof db) => {
        const [result] = await tx
          .update(memos)
          .set(updateValues)
          .where(
            and(
              eq(memos.memoId, memoId),
              eq(memos.uid, uid),
              eq(memos.deletedAt, 0),
              expectedUpdatedAt === undefined
                ? undefined
                : eq(memos.updatedAt, new Date(expectedUpdatedAt))
            )
          );
        if (result.affectedRows !== 1) return false;
        if (relationIds !== undefined) {
          await this.memoRelationService.replaceRelations(uid, memoId, relationIds ?? [], tx);
        }
        return true;
      });
      if (!changed) {
        if (expectedUpdatedAt !== undefined) throw new WriteConflictError();
        return null;
      }

      logger.info('Memo scalar data updated in MySQL:', { memoId, uid });

      // Update LanceDB complete record (scalar + embedding)
      const memosTable = await this.openMemosTable();
      const embeddingArray = Array.isArray(embedding) ? embedding : [...(embedding || [])];

      // Guarded edits can finish indexing out of order. A later version must
      // carry forward every field from the exact MySQL version it replaced.
      // Legacy partial updates have no verified base, so retain partial semantics.
      const full = expectedUpdatedAt !== undefined;
      const lanceUpdateValues = {
        content,
        embedding: embeddingArray,
        updatedAt: now,
        ...(full || type !== undefined
          ? { type: (type === undefined ? existingMemo.type : type) || 'text' }
          : {}),
        ...(full || categoryId !== undefined
          ? {
              categoryId: categoryId === undefined ? (existingMemo.categoryId ?? null) : categoryId,
            }
          : {}),
        ...(full || attachments !== undefined
          ? {
              attachments:
                attachments === undefined
                  ? (existingMemo.attachments ?? null)
                  : updateValues.attachments,
            }
          : {}),
        ...(full || isPublic !== undefined ? { isPublic: isPublic ?? existingMemo.isPublic } : {}),
        ...(full || source !== undefined
          ? { source: source === undefined ? (existingMemo.source ?? null) : source }
          : {}),
        ...(full || normalizedLocation !== undefined
          ? { location: serializeMemoLocation(effectiveLocation) }
          : {}),
        ...(full || tagsChanged ? { tagIds: finalTagIds.length ? finalTagIds : null } : {}),
      };

      await memosTable.update({
        where: `memoId = ${lanceStringLiteral(memoId)} AND uid = ${lanceStringLiteral(uid)} AND updatedAt <= to_timestamp_millis(${now})`,
        values: lanceUpdateValues,
      });

      logger.info('Memo complete record updated in LanceDB:', { memoId });

      if (tagsChanged) {
        for (const id of finalTagIds.filter((id) => !oldTagIds.includes(id))) {
          try {
            await this.tagService.incrementUsageCount(id, uid);
          } catch (error) {
            logger.warn(`Failed to increment usage count for tag ${id}:`, error);
          }
        }
        for (const id of oldTagIds.filter((id) => !finalTagIds.includes(id))) {
          try {
            await this.tagService.decrementUsageCount(id, uid);
          } catch (error) {
            logger.warn(`Failed to decrement usage count for tag ${id}:`, error);
          }
        }
      }

      // Build updated memo object
      const updatedMemo: MemoListItemDto = {
        memoId,
        uid,
        content,
        type: (type === undefined ? existingMemo.type : type) as 'text' | 'audio' | 'video',
        categoryId:
          categoryId === undefined ? existingMemo.categoryId || undefined : categoryId || undefined,
        attachments: finalAttachmentDtos,
        tagIds: finalTagIds,
        isPublic: isPublic === undefined ? existingMemo.isPublic : isPublic,
        source: source === undefined ? existingMemo.source || undefined : source || undefined,
        location:
          normalizedLocation === undefined
            ? parseStoredMemoLocation(existingMemo.location)
            : (normalizedLocation ?? undefined),
        createdAt: existingMemo.createdAt.getTime(),
        updatedAt: now,
      };

      // Enrich with tags and relations
      const itemsWithTags = await this.enrichTags(uid, [updatedMemo]);
      const enrichedItems = await this.enrichMemosWithRelations(uid, itemsWithTags);

      // Re-evaluate SR card if categoryId or tags changed (fire-and-forget, non-critical)
      const categoryChanged = categoryId !== undefined && categoryId !== existingMemo.categoryId;
      if (categoryChanged || tagsChanged) {
        this.spacedRepetitionService.reevaluateCard(uid, memoId).catch((error) => {
          logger.warn('Failed to re-evaluate SR card for memo:', { memoId, error });
        });
      }

      return {
        ...enrichedItems[0],
      } as MemoWithAttachmentsDto;
    } catch (error) {
      if (!(error instanceof WriteConflictError)) logger.error('Error updating memo:', error);
      throw error;
    }
  }

  /**
   * Delete a memo
   */
  async deleteMemo(memoId: string, uid: string): Promise<boolean> {
    try {
      const db = getDatabase();

      // Get the memo to verify it exists
      const results = await db
        .select()
        .from(memos)
        .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid), eq(memos.deletedAt, 0)))
        .limit(1);

      if (results.length === 0) {
        return false;
      }

      const deletedAt = Date.now();

      // Delete SR cards for this memo before deleting the memo
      await this.spacedRepetitionService.deleteCardsByMemo(memoId);

      // Use transaction for soft delete with cascade
      await withTransaction(async (tx) => {
        // Soft delete memo in MySQL
        await tx
          .update(memos)
          .set({ deletedAt })
          .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid), eq(memos.deletedAt, 0)));

        // Cascade soft delete to memo_relations (in same transaction)
        await this.memoRelationService.softDeleteRelationsByMemo(uid, memoId, deletedAt, tx);

        logger.info('Memo soft deleted in MySQL with cascade:', { memoId, uid, deletedAt });
      });

      // Soft delete memo in LanceDB (outside transaction)
      const memosTable = await this.openMemosTable();
      await memosTable.update({
        where: `memoId = ${lanceStringLiteral(memoId)}`,
        values: { deletedAt },
      });

      logger.info('Memo soft deleted in LanceDB:', { memoId, deletedAt });

      return true;
    } catch (error) {
      logger.error('Error deleting memo:', error);
      throw error;
    }
  }

  /**
   * Update memo tags (batch update)
   * Replaces all existing tags with the new tags array
   */
  async updateTags(
    memoId: string,
    uid: string,
    tags?: string[],
    tagIds?: string[]
  ): Promise<MemoWithAttachmentsDto | null> {
    try {
      const db = getDatabase();

      // Find existing memo
      const results = await db
        .select()
        .from(memos)
        .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid), eq(memos.deletedAt, 0)))
        .limit(1);

      if (results.length === 0) {
        return null;
      }

      const existingMemo = results[0];
      const existingTagIds = existingMemo.tagIds || [];

      // Resolve tags to tagIds
      let resolvedTagIds: string[] = [];
      if (tagIds && tagIds.length > 0) {
        resolvedTagIds = tagIds;
      } else if (tags && tags.length > 0) {
        resolvedTagIds = await this.tagService.resolveTagNamesToIds(tags, uid);
      }

      // Calculate tag usage changes
      const addedTagIds = resolvedTagIds.filter((id) => !existingTagIds.includes(id));
      const removedTagIds = existingTagIds.filter((id) => !resolvedTagIds.includes(id));

      const now = Math.max(Date.now(), existingMemo.updatedAt.getTime() + 1);

      // Update memo with new tag IDs
      await db
        .update(memos)
        .set({
          tagIds: resolvedTagIds.length > 0 ? resolvedTagIds : null,
          updatedAt: new Date(now),
        })
        .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid), eq(memos.deletedAt, 0)));

      // Update usage counts
      for (const tagId of addedTagIds) {
        try {
          await this.tagService.incrementUsageCount(tagId, uid);
        } catch (error) {
          logger.warn(`Failed to increment usage count for tag ${tagId}:`, error);
        }
      }

      for (const tagId of removedTagIds) {
        try {
          await this.tagService.decrementUsageCount(tagId, uid);
        } catch (error) {
          logger.warn(`Failed to decrement usage count for tag ${tagId}:`, error);
        }
      }

      // Get updated memo
      const attachmentIds = existingMemo.attachments || [];
      const attachmentDtos: AttachmentDto[] =
        attachmentIds.length > 0
          ? await this.attachmentService.getAttachmentsByIds(attachmentIds, uid)
          : [];

      const updatedMemo: MemoListItemDto = {
        memoId: existingMemo.memoId,
        uid: existingMemo.uid,
        content: existingMemo.content,
        type: (existingMemo.type as 'text' | 'audio' | 'video') || 'text',
        categoryId: existingMemo.categoryId || undefined,
        attachments: attachmentDtos,
        tagIds: resolvedTagIds,
        isPublic: existingMemo.isPublic,
        source: existingMemo.source || undefined,
        location: parseStoredMemoLocation(existingMemo.location),
        createdAt: existingMemo.createdAt.getTime(),
        updatedAt: now,
      };

      // Enrich with relations
      const enrichedItems = await this.enrichMemosWithRelations(uid, [updatedMemo]);

      return {
        ...enrichedItems[0],
      } as MemoWithAttachmentsDto;
    } catch (error) {
      logger.error('Error updating memo tags:', error);
      throw error;
    }
  }

  /**
   * Vector search for memos using semantic search with pagination
   * (KEEP EXISTING LANCEDB IMPLEMENTATION - NOT REFACTORED YET)
   */
  async vectorSearch(options: MemoVectorSearchOptions): Promise<PaginatedMemoListWithScoreDto> {
    try {
      const { uid, query, page = 1, limit = 20, categoryId, startDate, endDate } = options;

      if (!query || query.trim().length === 0) {
        throw new Error('Search query cannot be empty');
      }

      // Generate embedding for the query
      const queryEmbedding = await this.embeddingService.generateEmbedding(query);

      // Use memos table from LanceDB for vector search with filtering
      const memosTable = await this.openMemosTable();

      // Build filter string for LanceDB
      let filterStr = `uid = ${lanceStringLiteral(uid)} AND deletedAt = 0`;

      const isUncategorizedFilter = categoryId === UNCATEGORIZED_CATEGORY_ID;

      if (categoryId && !isUncategorizedFilter) {
        filterStr += ` AND categoryId = ${lanceStringLiteral(categoryId)}`;
      } else if (isUncategorizedFilter) {
        filterStr += ` AND categoryId IS NULL`;
      }

      if (startDate && !isNaN(startDate.getTime())) {
        filterStr += ` AND createdAt >= ${startDate.getTime()}`;
      }
      if (endDate && !isNaN(endDate.getTime())) {
        filterStr += ` AND createdAt <= ${endDate.getTime()}`;
      }

      // Perform vector search with filters in LanceDB
      const vectorResults = await memosTable
        .search(queryEmbedding)
        .where(filterStr)
        .limit(limit)
        .offset((page - 1) * limit)
        .toArray();

      if (vectorResults.length === 0) {
        return {
          items: [],
          pagination: {
            total: 0,
            page,
            limit,
            totalPages: 0,
          },
        };
      }

      // Get total count for pagination (approximate)
      const countResults = await memosTable
        .search(queryEmbedding)
        .where(filterStr)
        .limit(1000) // Get up to 1000 results for count
        .toArray();
      const total = countResults.length;

      // Convert to DTOs
      const items: MemoListItemWithScoreDto[] = [];
      for (const result of vectorResults) {
        const memo = result as any;

        // Convert Apache Arrow List to JavaScript array
        const attachmentIds = toStringList(memo.attachments);
        const attachmentDtos: AttachmentDto[] =
          attachmentIds.length > 0
            ? await this.attachmentService.getAttachmentsByIds(attachmentIds, uid)
            : [];

        // Convert Apache Arrow List to JavaScript array for tagIds
        const tagIds = toStringList(memo.tagIds);

        items.push({
          memoId: memo.memoId,
          uid: memo.uid,
          content: memo.content,
          type: (memo.type as 'text' | 'audio' | 'video') || 'text',
          categoryId: memo.categoryId || undefined,
          attachments: attachmentDtos,
          tagIds,
          isPublic: memo.isPublic ?? false,
          createdAt:
            typeof memo.createdAt === 'number'
              ? memo.createdAt
              : new Date(memo.createdAt).getTime(),
          updatedAt:
            typeof memo.updatedAt === 'number'
              ? memo.updatedAt
              : new Date(memo.updatedAt).getTime(),
          source: memo.source || undefined,
          location: parseStoredMemoLocation(memo.location),
          relevanceScore: Math.max(0, Math.min(1, 1 - (memo._distance || 0) / 2)),
        });
      }

      // Enrich items with tags
      const itemsWithTags = await this.enrichTags(uid, items);

      return {
        items: itemsWithTags,
        pagination: {
          total,
          page,
          limit,
          totalPages: Math.ceil(total / limit),
        },
      };
    } catch (error) {
      logger.error('Error in vector search:', error);
      throw error;
    }
  }

  /**
   * Get all memos by user ID (internal use)
   * Used for relation enrichment
   */
  async getAllMemosByUid(uid: string): Promise<Memo[]> {
    try {
      const db = getDatabase();
      return await db
        .select()
        .from(memos)
        .where(and(eq(memos.uid, uid), eq(memos.deletedAt, 0)));
    } catch (error) {
      logger.error('Error getting all memos by uid:', error);
      throw error;
    }
  }

  /**
   * Get total memo count for a user
   */
  async getMemoCount(uid: string): Promise<number> {
    try {
      const db = getDatabase();
      const result = await db
        .select({ count: sql<number>`count(*)` })
        .from(memos)
        .where(and(eq(memos.uid, uid), eq(memos.deletedAt, 0)));

      return result[0]?.count || 0;
    } catch (error) {
      logger.error('Error getting memo count:', error);
      throw error;
    }
  }

  /**
   * Get memo by offset (for iteration)
   */
  async getMemoByOffset(uid: string, offset: number): Promise<Memo | null> {
    try {
      const db = getDatabase();
      const results = await db
        .select()
        .from(memos)
        .where(and(eq(memos.uid, uid), eq(memos.deletedAt, 0)))
        .orderBy(desc(memos.createdAt))
        .limit(1)
        .offset(offset);

      return results[0] || null;
    } catch (error) {
      logger.error('Error getting memo by offset:', error);
      throw error;
    }
  }

  /**
   * Find related memos using vector similarity
   * (KEEP EXISTING LANCEDB IMPLEMENTATION)
   */
  async findRelatedMemos(
    memoId: string,
    uid: string,
    page: number = 1,
    limit: number = 10
  ): Promise<PaginatedMemoListWithScoreDto | null> {
    try {
      // Verify ownership from MySQL first: memo must exist, belong to uid, and not be deleted
      const db = getDatabase();
      const ownerCheck = await db
        .select({ memoId: memos.memoId })
        .from(memos)
        .where(and(eq(memos.memoId, memoId), eq(memos.uid, uid), eq(memos.deletedAt, 0)))
        .limit(1);

      if (ownerCheck.length === 0) {
        // Foreign or non-existent memo id — do not reach vector similarity search
        return null;
      }

      // Get the memo's embedding from LanceDB (ownership confirmed)
      const memosTable = await this.openMemosTable();
      const vectorResults = await memosTable
        .query()
        .where(
          `memoId = ${lanceStringLiteral(memoId)} AND uid = ${lanceStringLiteral(
            uid
          )} AND deletedAt = 0`
        )
        .limit(1)
        .toArray();

      if (vectorResults.length === 0) {
        // Embedding not yet indexed — treat as not found
        return null;
      }

      const memoEmbedding = (vectorResults[0] as any).embedding;

      // Search for similar memos (excluding the query memo itself)
      const offset = (page - 1) * limit;
      const similarMemos = await memosTable
        .search(memoEmbedding)
        .where(`uid = ${lanceStringLiteral(uid)} AND deletedAt = 0`) // Filter by user and not deleted
        .limit(limit + offset + 1) // +1 to exclude self
        .toArray();

      // Filter out the query memo itself and apply pagination
      const filteredResults = similarMemos
        .filter((m: any) => m.memoId !== memoId)
        .slice(offset, offset + limit);

      const total = similarMemos.filter((m: any) => m.memoId !== memoId).length;

      // Get scalar data from MySQL
      const memoIds = filteredResults.map((m: any) => m.memoId);

      if (memoIds.length === 0) {
        return {
          items: [],
          pagination: {
            total: 0,
            page,
            limit,
            totalPages: 0,
          },
        };
      }

      const memosFromDb = await db
        .select()
        .from(memos)
        .where(and(eq(memos.uid, uid), eq(memos.deletedAt, 0), inArray(memos.memoId, memoIds)));

      // Build result map
      const memoMap = new Map<string, any>();
      for (const fr of filteredResults) {
        memoMap.set((fr as any).memoId, {
          distance: (fr as any)._distance || 0,
        });
      }

      // Convert to DTOs
      const items: MemoListItemWithScoreDto[] = [];
      for (const memo of memosFromDb) {
        const vectorInfo = memoMap.get(memo.memoId);
        const attachmentIds = memo.attachments || [];
        const attachmentDtos: AttachmentDto[] =
          attachmentIds.length > 0
            ? await this.attachmentService.getAttachmentsByIds(attachmentIds, uid)
            : [];

        items.push({
          memoId: memo.memoId,
          uid: memo.uid,
          content: memo.content,
          type: (memo.type as 'text' | 'audio' | 'video') || 'text',
          categoryId: memo.categoryId || undefined,
          attachments: attachmentDtos,
          tagIds: memo.tagIds || [],
          source: memo.source || undefined,
          location: parseStoredMemoLocation(memo.location),
          createdAt: memo.createdAt.getTime(),
          updatedAt: memo.updatedAt.getTime(),
          relevanceScore: Math.max(0, Math.min(1, 1 - (vectorInfo?.distance || 0) / 2)),
        });
      }

      // Enrich items with tags
      const itemsWithTags = await this.enrichTags(uid, items);

      return {
        items: itemsWithTags,
        pagination: {
          total,
          page,
          limit,
          totalPages: Math.ceil(total / limit),
        },
      };
    } catch (error) {
      logger.error('Error finding related memos:', error);
      throw error;
    }
  }

  /**
   * Get multiple memos by their IDs
   */
  async getMemosByIds(memoIds: string[], uid: string): Promise<MemoListItemDto[]> {
    try {
      if (!memoIds || memoIds.length === 0) {
        return [];
      }

      const db = getDatabase();
      const results = await db
        .select()
        .from(memos)
        .where(and(eq(memos.uid, uid), eq(memos.deletedAt, 0), inArray(memos.memoId, memoIds)));

      // Convert to DTOs
      const items: MemoListItemDto[] = [];
      for (const memo of results) {
        const attachmentIds = memo.attachments || [];
        const attachmentDtos: AttachmentDto[] =
          attachmentIds.length > 0
            ? await this.attachmentService.getAttachmentsByIds(attachmentIds, uid)
            : [];

        items.push({
          memoId: memo.memoId,
          uid: memo.uid,
          content: memo.content,
          type: (memo.type as 'text' | 'audio' | 'video') || 'text',
          categoryId: memo.categoryId || undefined,
          attachments: attachmentDtos,
          tagIds: memo.tagIds || [],
          isPublic: memo.isPublic,
          createdAt: memo.createdAt.getTime(),
          updatedAt: memo.updatedAt.getTime(),
          source: memo.source || undefined,
          location: parseStoredMemoLocation(memo.location),
        });
      }

      // Enrich items with tags
      const itemsWithTags = await this.enrichTags(uid, items);

      return itemsWithTags;
    } catch (error) {
      logger.error('Error getting memos by IDs:', error);
      throw error;
    }
  }

  /**
   * List-page memo cards for the given ids, including tags, attachments, and relations.
   * Result order follows memoIds. Missing or deleted memos are omitted.
   */
  async getListItemsByIds(memoIds: string[], uid: string): Promise<MemoListItemDto[]> {
    const items = await this.getMemosByIds(memoIds, uid);
    const enriched = await this.enrichMemosWithRelations(uid, items);
    const byId = new Map(enriched.map((item) => [item.memoId, item]));
    return memoIds.flatMap((memoId) => {
      const item = byId.get(memoId);
      return item ? [item] : [];
    });
  }

  /**
   * Enrich memo list items with their relation data
   * Uses batch queries to avoid N+1 performance issues and full-table scans
   */
  private async enrichMemosWithRelations(
    uid: string,
    items: MemoListItemDto[]
  ): Promise<MemoListItemDto[]> {
    try {
      if (items.length === 0) return items;

      // 1. Batch fetch all relations for the given items in a single query
      const sourceMemoIds = items.map((item) => item.memoId);
      const relationsMap = await this.memoRelationService.getRelatedMemosBatch(uid, sourceMemoIds);

      // 2. Collect all unique related memo IDs that are actually needed
      const allRelatedIds = [...new Set([...relationsMap.values()].flat())];
      if (allRelatedIds.length === 0) {
        return items.map((item) => ({ ...item, relations: undefined }));
      }

      // 3. Fetch only the needed memos (no full-table scan)
      const relatedMemos = await this.getMemosByIds(allRelatedIds, uid);
      const memosMap = new Map(relatedMemos.map((m) => [m.memoId, m]));

      // 4. Assemble results
      return items.map((item) => {
        const relatedIds = relationsMap.get(item.memoId);
        if (!relatedIds || relatedIds.length === 0) {
          return { ...item, relations: undefined };
        }

        const relations = relatedIds
          .map((id) => memosMap.get(id))
          .filter((m): m is MemoListItemDto => m !== undefined);

        return {
          ...item,
          relations: relations.length > 0 ? relations : undefined,
        };
      });
    } catch (error) {
      logger.error('Error enriching memos with relations:', error);
      return items;
    }
  }

  /**
   * Get activity stats for calendar heatmap
   * (KEEP EXISTING MYSQL IMPLEMENTATION)
   */
  async getActivityStats(uid: string, days: number = 90): Promise<MemoActivityStatsDto> {
    try {
      const db = getDatabase();

      // Calculate date range
      const endDate = new Date();
      const startDate = new Date();
      startDate.setDate(endDate.getDate() - days);

      // Format date key as YYYY-MM-DD in UTC
      const formatDateKeyUTC = (date: Date) => {
        const year = date.getUTCFullYear();
        const month = String(date.getUTCMonth() + 1).padStart(2, '0');
        const day = String(date.getUTCDate()).padStart(2, '0');
        return `${year}-${month}-${day}`;
      };

      // Get memos within date range
      const memosInRange = await db
        .select()
        .from(memos)
        .where(
          and(
            eq(memos.uid, uid),
            eq(memos.deletedAt, 0),
            gte(memos.createdAt, startDate),
            lte(memos.createdAt, endDate)
          )
        );

      // Group memos by date
      const dateCountMap = new Map<string, number>();

      for (const memo of memosInRange) {
        const dateKey = formatDateKeyUTC(memo.createdAt);
        dateCountMap.set(dateKey, (dateCountMap.get(dateKey) || 0) + 1);
      }

      // Convert to array
      const items: MemoActivityStatsItemDto[] = Array.from(dateCountMap.entries()).map(
        ([date, count]) => ({
          date,
          count,
        })
      );

      return {
        items,
        startDate: formatDateKeyUTC(startDate),
        endDate: formatDateKeyUTC(endDate),
      };
    } catch (error) {
      logger.error('Error getting activity stats:', error);
      throw error;
    }
  }

  /**
   * Get "On This Day" memos
   */
  async getOnThisDayMemos(uid: string): Promise<OnThisDayResponseDto> {
    try {
      const db = getDatabase();
      const today = new Date();
      const currentMonth = today.getUTCMonth() + 1;
      const currentDay = today.getUTCDate();

      // Filter memos at the SQL level using MONTH/DAY/YEAR functions
      const memosOnThisDay = await db
        .select()
        .from(memos)
        .where(
          and(
            eq(memos.uid, uid),
            eq(memos.deletedAt, 0),
            sql`MONTH(${memos.createdAt}) = ${currentMonth}`,
            sql`DAY(${memos.createdAt}) = ${currentDay}`,
            sql`YEAR(${memos.createdAt}) != ${today.getUTCFullYear()}`
          )
        );

      // Convert to array of OnThisDayMemoDto
      const items: OnThisDayMemoDto[] = [];

      for (const memo of memosOnThisDay) {
        const year = memo.createdAt.getUTCFullYear();

        const memoDto: OnThisDayMemoDto = {
          memoId: memo.memoId,
          content: memo.content,
          createdAt: memo.createdAt.getTime(),
          year,
        };

        items.push(memoDto);
      }

      // Sort by year descending (newest first)
      items.sort((a, b) => b.year - a.year);

      // Format todayMonthDay as MM-DD
      const monthDay = `${String(currentMonth).padStart(2, '0')}-${String(currentDay).padStart(2, '0')}`;

      return {
        items,
        total: items.length,
        todayMonthDay: monthDay,
      };
    } catch (error) {
      logger.error('Error getting on this day memos:', error);
      throw error;
    }
  }

  /**
   * Get public memos with pagination
   */
  async getPublicMemos(
    uid: string,
    page: number = 1,
    limit: number = 20,
    sortBy: 'createdAt' | 'updatedAt' = 'createdAt',
    sortOrder: 'asc' | 'desc' = 'desc'
  ): Promise<PaginatedMemoListDto> {
    try {
      const db = getDatabase();
      const offset = (page - 1) * limit;

      // Get total count for this user's public memos
      const countResult = await db
        .select({ count: sql<number>`count(*)` })
        .from(memos)
        .where(and(eq(memos.uid, uid), eq(memos.isPublic, true), eq(memos.deletedAt, 0)));

      const total = countResult[0]?.count || 0;

      // Determine sort column and direction
      const sortColumn = sortBy === 'createdAt' ? memos.createdAt : memos.updatedAt;
      const sortDirection = sortOrder === 'asc' ? asc(sortColumn) : desc(sortColumn);

      // Get paginated results
      const results = await db
        .select()
        .from(memos)
        .where(and(eq(memos.uid, uid), eq(memos.isPublic, true), eq(memos.deletedAt, 0)))
        .orderBy(sortDirection)
        .limit(limit)
        .offset(offset);

      // Convert to DTOs
      const items: MemoListItemDto[] = [];
      for (const memo of results) {
        const attachmentIds = memo.attachments || [];
        const attachmentDtos: AttachmentDto[] =
          attachmentIds.length > 0
            ? await this.attachmentService.getAttachmentsByIds(attachmentIds, memo.uid)
            : [];

        items.push({
          memoId: memo.memoId,
          uid: memo.uid,
          content: memo.content,
          type: (memo.type as 'text' | 'audio' | 'video') || 'text',
          categoryId: memo.categoryId || undefined,
          attachments: attachmentDtos,
          tagIds: memo.tagIds || [],
          isPublic: memo.isPublic,
          source: memo.source || undefined,
          location: parseStoredMemoLocation(memo.location),
          createdAt: memo.createdAt.getTime(),
          updatedAt: memo.updatedAt.getTime(),
        });
      }

      // Enrich items with tags
      const itemsWithTags: MemoListItemDto[] = [];
      for (const item of items) {
        const enriched = await this.enrichTags(item.uid, [item]);
        itemsWithTags.push(enriched[0]);
      }

      return {
        items: itemsWithTags,
        pagination: {
          total,
          page,
          limit,
          totalPages: Math.ceil(total / limit),
        },
      };
    } catch (error) {
      logger.error('Error getting public memos:', error);
      throw error;
    }
  }

  /**
   * Get random public memo
   */
  async getRandomPublicMemo(uid: string): Promise<MemoListItemDto | null> {
    try {
      const db = getDatabase();

      // Get all public memos for this user
      const publicMemos = await db
        .select()
        .from(memos)
        .where(and(eq(memos.uid, uid), eq(memos.isPublic, true), eq(memos.deletedAt, 0)));

      if (publicMemos.length === 0) {
        return null;
      }

      // Pick random memo
      const randomIndex = Math.floor(Math.random() * publicMemos.length);
      const memo = publicMemos[randomIndex];

      const attachmentIds = memo.attachments || [];
      const attachmentDtos: AttachmentDto[] =
        attachmentIds.length > 0
          ? await this.attachmentService.getAttachmentsByIds(attachmentIds, uid)
          : [];

      const memoItem: MemoListItemDto = {
        memoId: memo.memoId,
        uid: memo.uid,
        content: memo.content,
        type: (memo.type as 'text' | 'audio' | 'video') || 'text',
        categoryId: memo.categoryId || undefined,
        attachments: attachmentDtos,
        tagIds: memo.tagIds || [],
        isPublic: memo.isPublic,
        source: memo.source || undefined,
        location: parseStoredMemoLocation(memo.location),
        createdAt: memo.createdAt.getTime(),
        updatedAt: memo.updatedAt.getTime(),
      };

      // Enrich with tags
      const enriched = await this.enrichTags(uid, [memoItem]);

      return enriched[0];
    } catch (error) {
      logger.error('Error getting random public memo:', error);
      throw error;
    }
  }

  /**
   * Get public memo by ID (no auth required)
   */
  async getPublicMemoById(memoId: string): Promise<MemoWithAttachmentsDto | null> {
    try {
      const db = getDatabase();

      const results = await db
        .select()
        .from(memos)
        .where(and(eq(memos.memoId, memoId), eq(memos.isPublic, true), eq(memos.deletedAt, 0)))
        .limit(1);

      if (results.length === 0) {
        return null;
      }

      const memo = results[0];
      const attachmentIds = memo.attachments || [];
      const attachmentDtos: AttachmentDto[] =
        attachmentIds.length > 0
          ? await this.attachmentService.getAttachmentsByIds(attachmentIds, memo.uid)
          : [];

      const memoWithAttachments: MemoListItemDto = {
        memoId: memo.memoId,
        uid: memo.uid,
        content: memo.content,
        type: (memo.type as 'text' | 'audio' | 'video') || 'text',
        categoryId: memo.categoryId || undefined,
        attachments: attachmentDtos,
        tagIds: memo.tagIds || [],
        isPublic: memo.isPublic,
        createdAt: memo.createdAt.getTime(),
        updatedAt: memo.updatedAt.getTime(),
        source: memo.source || undefined,
        location: parseStoredMemoLocation(memo.location),
      };

      // Enrich with tags
      const itemsWithTags = await this.enrichTags(memo.uid, [memoWithAttachments]);

      // Enrich with relations
      const enrichedItems = await this.enrichMemosWithRelations(memo.uid, itemsWithTags);

      return {
        ...enrichedItems[0],
      } as MemoWithAttachmentsDto;
    } catch (error) {
      logger.error('Error getting public memo by ID:', error);
      throw error;
    }
  }
}
