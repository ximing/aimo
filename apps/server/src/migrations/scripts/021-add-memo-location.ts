/**
 * Migration v21: Add location field to memos table
 * Adds nullable JSON string column for storing geographic location metadata
 */

import { logger } from '../../utils/logger.js';

import type { Migration } from '../types.js';
import type { Connection } from '@lancedb/lancedb';

export const addLocationToMemosMigration: Migration = {
  version: 21,
  tableName: 'memos',
  description: 'Add location field to memos table for storing geographic location JSON',
  up: async (connection: Connection) => {
    try {
      const memosTable = await connection.openTable('memos');

      const newColumns = [
        {
          name: 'location',
          valueSql: 'CAST(NULL AS STRING)',
        },
      ];

      await memosTable.addColumns(newColumns);
      logger.info('Successfully added location column to memos table');
    } catch (error: any) {
      if (
        error.message?.includes('already exists') ||
        error.message?.includes('duplicate') ||
        error.message?.includes('Type conflicts between location')
      ) {
        logger.info('Location column already exists in memos table, skipping migration');
        return;
      }
      logger.error('Error running migration v21:', error);
      throw error;
    }
  },
};
