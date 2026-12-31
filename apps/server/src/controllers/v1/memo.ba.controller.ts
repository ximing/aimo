import { JsonController, Post, QueryParam, Body, UseBefore } from 'routing-controllers';
import { Service } from 'typedi';

import { ErrorCode } from '../../constants/error-codes.js';
import { baAuthInterceptor } from '../../middlewares/ba-auth.interceptor.js';
import { CategoryService } from '../../services/category.service.js';
import { MemoService } from '../../services/memo.service.js';
import { UserService } from '../../services/user.service.js';
import { logger } from '../../utils/logger.js';
import { normalizeMemoLocation } from '../../utils/location.js';
import { MemoInputError } from '../../utils/memo-input.js';
import { ResponseUtil as ResponseUtility } from '../../utils/response.js';

import type { CreateMemoDto } from '@aimo/dto';

type CreateMemoByBADto = CreateMemoDto & {
  category?: string;
};

@Service()
@JsonController('/api/v1/memos/ba')
export class MemoBAController {
  constructor(
    private memoService: MemoService,
    private userService: UserService,
    private categoryService: CategoryService
  ) {}

  /**
   * Create a memo via BA authentication (no JWT required)
   * User ID is passed as a query parameter
   * Requires BA_AUTH_TOKEN in environment variable
   */
  @Post('/create')
  @UseBefore(baAuthInterceptor)
  async createMemoByBA(@QueryParam('uid') uid: string, @Body() memoData: CreateMemoByBADto) {
    try {
      if (!uid) {
        return ResponseUtility.error(ErrorCode.PARAMS_ERROR, 'User ID (uid) is required');
      }

      // Verify user exists
      const user = await this.userService.findUserByUid(uid);
      if (!user) {
        return ResponseUtility.error(ErrorCode.NOT_FOUND, 'User not found');
      }

      if (typeof memoData.content !== 'string') {
        return ResponseUtility.error(ErrorCode.PARAMS_ERROR, '无效的笔记内容');
      }

      let resolvedCategoryId = memoData.categoryId;

      if (memoData.category !== undefined) {
        const categoryName = memoData.category.trim();
        if (!categoryName) {
          return ResponseUtility.error(ErrorCode.PARAMS_ERROR, 'Category cannot be empty');
        }

        const existingCategory = await this.categoryService.getCategoryByName(uid, categoryName);
        if (existingCategory) {
          resolvedCategoryId = existingCategory.categoryId;
        } else {
          try {
            const createdCategory = await this.categoryService.createCategory(uid, {
              name: categoryName,
            });
            resolvedCategoryId = createdCategory.categoryId;
          } catch (createCategoryError) {
            // Handle concurrent requests creating the same category name.
            if (
              createCategoryError instanceof Error &&
              createCategoryError.message.includes('already exists')
            ) {
              const latestCategory = await this.categoryService.getCategoryByName(
                uid,
                categoryName
              );
              if (!latestCategory) {
                throw createCategoryError;
              }
              resolvedCategoryId = latestCategory.categoryId;
            } else {
              throw createCategoryError;
            }
          }
        }
      }
      let location: ReturnType<typeof normalizeMemoLocation> = null;
      if (memoData.location !== undefined) {
        try {
          location = normalizeMemoLocation(memoData.location);
        } catch (validationError) {
          return ResponseUtility.error(
            ErrorCode.PARAMS_ERROR,
            validationError instanceof Error ? validationError.message : 'Invalid location'
          );
        }
      }

      logger.info('ba create memo', memoData);
      const memo = await this.memoService.createMemo(
        uid,
        memoData.content,
        memoData.type,
        memoData.attachments,
        resolvedCategoryId,
        memoData.relationIds,
        memoData.isPublic,
        memoData.createdAt,
        memoData.updatedAt,
        memoData.tags,
        memoData.tagIds,
        memoData.source,
        location ?? undefined
      );
      return ResponseUtility.success({
        message: 'Memo created successfully via BA authentication',
        memo,
      });
    } catch (error) {
      if (error instanceof MemoInputError) {
        return ResponseUtility.error(ErrorCode.PARAMS_ERROR, error.message);
      }
      logger.error('Create memo by BA error:', error);
      return ResponseUtility.error(ErrorCode.DB_ERROR);
    }
  }
}
