import { and, eq, inArray, or, sql } from 'drizzle-orm';
import { Service } from 'typedi';

import { getDatabase } from '../db/connection.js';
import { memoRelations } from '../db/schema/index.js';
import { OBJECT_TYPE } from '../models/constant/type.js';
import { generateTypeId } from '../utils/id.js';
import { logger } from '../utils/logger.js';

import type { MemoRelationRecord } from '../models/db/schema.js';

@Service()
export class MemoRelationService {
  /**
   * Create a relation from sourceMemoId to targetMemoId
   */
  async createRelation(
    uid: string,
    sourceMemoId: string,
    targetMemoId: string
  ): Promise<MemoRelationRecord> {
    try {
      if (sourceMemoId === targetMemoId) {
        throw new Error('A memo cannot be related to itself');
      }

      const relationId = generateTypeId(OBJECT_TYPE.RELATION);

      const db = getDatabase();
      await db.insert(memoRelations).values({
        relationId,
        uid,
        sourceMemoId,
        targetMemoId,
      });

      // Fetch the created relation to get auto-generated timestamp
      const [relation] = await db
        .select()
        .from(memoRelations)
        .where(eq(memoRelations.relationId, relationId))
        .limit(1);

      return {
        relationId: relation.relationId,
        uid: relation.uid,
        sourceMemoId: relation.sourceMemoId,
        targetMemoId: relation.targetMemoId,
        deletedAt: BigInt(relation.deletedAt),
        createdAt: relation.createdAt.getTime(),
      };
    } catch (error) {
      logger.error('Failed to create relation:', error);
      throw error;
    }
  }

  /**
   * Get all related memos for a given source memo (A's relations)
   */
  async getRelatedMemos(uid: string, sourceMemoId: string): Promise<string[]> {
    try {
      const db = getDatabase();
      const results = await db
        .select()
        .from(memoRelations)
        .where(
          and(
            eq(memoRelations.uid, uid),
            eq(memoRelations.sourceMemoId, sourceMemoId),
            eq(memoRelations.deletedAt, 0)
          )
        );

      return results.map((record) => record.targetMemoId);
    } catch (error) {
      logger.error('Failed to get related memos:', error);
      throw error;
    }
  }

  /**
   * Batch get related memos for multiple source memos in a single query
   * Returns a map of sourceMemoId -> targetMemoId[]
   */
  async getRelatedMemosBatch(uid: string, sourceMemoIds: string[]): Promise<Map<string, string[]>> {
    try {
      if (sourceMemoIds.length === 0) {
        return new Map();
      }

      const db = getDatabase();
      const results = await db
        .select()
        .from(memoRelations)
        .where(
          and(
            eq(memoRelations.uid, uid),
            inArray(memoRelations.sourceMemoId, sourceMemoIds),
            eq(memoRelations.deletedAt, 0)
          )
        );

      const map = new Map<string, string[]>();
      for (const record of results) {
        const existing = map.get(record.sourceMemoId);
        if (existing) {
          existing.push(record.targetMemoId);
        } else {
          map.set(record.sourceMemoId, [record.targetMemoId]);
        }
      }
      return map;
    } catch (error) {
      logger.error('Failed to batch get related memos:', error);
      throw error;
    }
  }

  /**
   * Delete a single relation
   */
  async deleteRelation(uid: string, sourceMemoId: string, targetMemoId: string): Promise<boolean> {
    try {
      const db = getDatabase();
      await db
        .delete(memoRelations)
        .where(
          and(
            eq(memoRelations.uid, uid),
            eq(memoRelations.sourceMemoId, sourceMemoId),
            eq(memoRelations.targetMemoId, targetMemoId),
            eq(memoRelations.deletedAt, 0)
          )
        );

      return true;
    } catch (error) {
      logger.error('Failed to delete relation:', error);
      throw error;
    }
  }

  /**
   * Delete all relations from a source memo (cascading delete)
   */
  async deleteRelationsBySourceMemo(uid: string, sourceMemoId: string): Promise<void> {
    try {
      const db = getDatabase();
      await db
        .delete(memoRelations)
        .where(
          and(
            eq(memoRelations.uid, uid),
            eq(memoRelations.sourceMemoId, sourceMemoId),
            eq(memoRelations.deletedAt, 0)
          )
        );
    } catch (error) {
      logger.error('Failed to delete relations by source memo:', error);
      throw error;
    }
  }

  /**
   * Delete all relations to a target memo (cleanup when target is deleted)
   */
  async deleteRelationsByTargetMemo(uid: string, targetMemoId: string): Promise<void> {
    try {
      const db = getDatabase();
      await db
        .delete(memoRelations)
        .where(
          and(
            eq(memoRelations.uid, uid),
            eq(memoRelations.targetMemoId, targetMemoId),
            eq(memoRelations.deletedAt, 0)
          )
        );
    } catch (error) {
      logger.error('Failed to delete relations by target memo:', error);
      throw error;
    }
  }

  /**
   * Replace all relations for a source memo (update relations)
   */
  async replaceRelations(
    uid: string,
    sourceMemoId: string,
    targetMemoIds: string[],
    tx = getDatabase()
  ): Promise<void> {
    if (targetMemoIds.includes(sourceMemoId)) {
      throw new Error('A memo cannot be related to itself');
    }
    // Hold the memo row lock until its relations are committed. A delayed side effect
    // from an earlier edit must never overwrite a later version's relations.
    await tx
      .delete(memoRelations)
      .where(
        and(
          eq(memoRelations.uid, uid),
          eq(memoRelations.sourceMemoId, sourceMemoId),
          eq(memoRelations.deletedAt, 0)
        )
      );
    if (!targetMemoIds.length) return;
    await tx.insert(memoRelations).values(
      [...new Set(targetMemoIds)].map((targetMemoId) => ({
        relationId: generateTypeId(OBJECT_TYPE.RELATION),
        uid,
        sourceMemoId,
        targetMemoId,
      }))
    );
  }

  /**
   * Get all memos that link to the given target memo (backlinks)
   * Returns array of source memo IDs that have relations pointing to targetMemoId
   */
  async getBacklinks(uid: string, targetMemoId: string): Promise<string[]> {
    try {
      const db = getDatabase();
      const results = await db
        .select()
        .from(memoRelations)
        .where(
          and(
            eq(memoRelations.uid, uid),
            eq(memoRelations.targetMemoId, targetMemoId),
            eq(memoRelations.deletedAt, 0)
          )
        );

      return results.map((record) => record.sourceMemoId);
    } catch (error) {
      logger.error('Failed to get backlinks:', error);
      throw error;
    }
  }

  /**
   * Soft delete all relations where the memo is either source or target (cascade on memo deletion)
   * @param tx - Optional transaction context for atomic operations
   */
  async softDeleteRelationsByMemo(
    uid: string,
    memoId: string,
    deletedAt: number,
    tx?: any
  ): Promise<void> {
    try {
      const db = tx || getDatabase();

      // Soft delete relations where memoId is either source or target
      await db
        .update(memoRelations)
        .set({ deletedAt })
        .where(
          and(
            eq(memoRelations.uid, uid),
            or(eq(memoRelations.sourceMemoId, memoId), eq(memoRelations.targetMemoId, memoId)),
            eq(memoRelations.deletedAt, 0)
          )
        );

      logger.info('Soft deleted memo relations:', { uid, memoId, deletedAt });
    } catch (error) {
      logger.error('Failed to soft delete relations by memo:', error);
      throw error;
    }
  }

  /**
   * Restore relations where both source and target memos are now not deleted
   * Only restores relations where both memos have deletedAt = 0
   * @param tx - Optional transaction context for atomic operations
   */
  async restoreRelationsByMemo(uid: string, memoId: string, tx?: any): Promise<void> {
    try {
      const db = tx || getDatabase();

      // Restore relations where:
      // 1. The relation involves this memo (as source or target)
      // 2. The relation is currently deleted (deletedAt > 0)
      // 3. Both memos involved in the relation are not deleted (deletedAt = 0)
      await db
        .update(memoRelations)
        .set({ deletedAt: 0 })
        .where(
          and(
            eq(memoRelations.uid, uid),
            or(eq(memoRelations.sourceMemoId, memoId), eq(memoRelations.targetMemoId, memoId)),
            sql`${memoRelations.deletedAt} > 0`
          )
        );

      logger.info('Restored memo relations:', { uid, memoId });
    } catch (error) {
      logger.error('Failed to restore relations by memo:', error);
      throw error;
    }
  }
}
