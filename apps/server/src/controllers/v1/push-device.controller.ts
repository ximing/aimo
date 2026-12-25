import { JsonController, Get, Post, Delete, Param, Body, CurrentUser } from 'routing-controllers';
import { Service } from 'typedi';

import { ErrorCode } from '../../constants/error-codes.js';
import { harmonyPushReady } from '../../services/harmony-push.js';
import { PushDeviceService } from '../../services/push-device.service.js';
import { logger } from '../../utils/logger.js';
import { ResponseUtil as ResponseUtility } from '../../utils/response.js';

import type { RegisterPushDeviceDto, UserInfoDto } from '@aimo/dto';

@Service()
@JsonController('/api/v1/push-devices')
export class PushDeviceV1Controller {
  constructor(private pushDeviceService: PushDeviceService) {}

  @Get('/harmonyos')
  async harmonyStatus(@CurrentUser() user: UserInfoDto) {
    if (!user?.uid) return ResponseUtility.error(ErrorCode.UNAUTHORIZED);
    return ResponseUtility.success({ enabled: await harmonyPushReady() });
  }

  @Post()
  async register(@Body() data: RegisterPushDeviceDto, @CurrentUser() user: UserInfoDto) {
    try {
      if (!user?.uid) {
        return ResponseUtility.error(ErrorCode.UNAUTHORIZED);
      }

      const token = typeof data?.token === 'string' ? data.token.trim() : '';
      if (data?.provider !== 'huawei' && data?.provider !== 'harmonyos') {
        return ResponseUtility.error(ErrorCode.PARAMS_ERROR, 'Unknown push provider');
      }
      if (token.length === 0 || token.length > 512 || /\s/.test(token)) {
        return ResponseUtility.error(ErrorCode.PARAMS_ERROR, 'Push token is invalid');
      }

      if (data.provider === 'harmonyos' && !(await harmonyPushReady())) {
        return ResponseUtility.error(ErrorCode.EXTERNAL_SERVICE_ERROR, '鸿蒙推送暂未开通');
      }
      const device = await this.pushDeviceService.register(user.uid, data.provider, token);
      if (
        data.provider === 'harmonyos' &&
        typeof data.previousId === 'string' &&
        data.previousId &&
        data.previousId !== device.id
      ) {
        await this.pushDeviceService.unregisterHarmony(user.uid, data.previousId);
      }
      return ResponseUtility.success(device, 'Push device registered');
    } catch {
      // Drizzle errors can include statement parameters, including a device token.
      logger.error('Register push device failed');
      return ResponseUtility.error(ErrorCode.DB_ERROR);
    }
  }

  @Delete('/harmonyos/:id')
  async unregisterHarmony(@Param('id') id: string, @CurrentUser() user: UserInfoDto) {
    if (!user?.uid) return ResponseUtility.error(ErrorCode.UNAUTHORIZED);
    try {
      await this.pushDeviceService.unregisterHarmony(user.uid, id);
      return ResponseUtility.success({ removed: true });
    } catch {
      logger.error('Remove HarmonyOS push device failed');
      return ResponseUtility.error(ErrorCode.DB_ERROR);
    }
  }
}
