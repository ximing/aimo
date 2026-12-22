import 'reflect-metadata';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

import { UserFeatureConfigController } from '../controllers/v1/user-feature-config.controller.js';

import type { UserFeatureConfigService } from '../services/user-feature-config.service.js';
import type { UserModelService } from '../services/user-model.service.js';
import type { UserInfoDto } from '@aimo/dto';

jest.mock('../services/user-model.service.js', () => ({ UserModelService: class {} }));
jest.mock('../services/user-feature-config.service.js', () => ({
  UserFeatureConfigService: class {},
}));
jest.mock('../utils/logger.js', () => ({ logger: { error: jest.fn() } }));

describe('tag model settings', () => {
  const configs = { getTagModelId: jest.fn(), setTagModelId: jest.fn() };
  const models = { getModel: jest.fn() };
  const controller = new UserFeatureConfigController(
    configs as unknown as UserFeatureConfigService,
    models as unknown as UserModelService
  );
  const user = { uid: 'owner' } as UserInfoDto;

  beforeEach(() => jest.resetAllMocks());

  it('registers the config endpoint before the SPA catch-all', () => {
    // Importing the full controller registry also starts the native database dependencies.
    const source = readFileSync(join(__dirname, '../controllers/index.ts'), 'utf8');
    const registry = source.split('export const controllers =')[1];
    expect(registry).toMatch(/\bUserFeatureConfigController\b[\s\S]*\bStaticController\b/);
  });

  it('returns an explicit default when the user has no preference', async () => {
    configs.getTagModelId.mockResolvedValue(null);
    expect(await controller.getTagModel(user)).toMatchObject({
      code: 0,
      data: { userModelId: null },
    });
    expect(configs.getTagModelId).toHaveBeenCalledWith('owner');
  });

  it('saves only an owned model and supports restoring the default', async () => {
    models.getModel.mockResolvedValue({ id: 'mine' });
    expect(await controller.updateTagModel(user, { userModelId: 'mine' })).toMatchObject({
      code: 0,
      data: { userModelId: 'mine' },
    });
    expect(models.getModel).toHaveBeenCalledWith('mine', 'owner');
    expect(configs.setTagModelId).toHaveBeenCalledWith('owner', 'mine');
    expect(await controller.updateTagModel(user, { userModelId: null })).toMatchObject({
      code: 0,
      data: { userModelId: null },
    });
    expect(configs.setTagModelId).toHaveBeenLastCalledWith('owner', null);
  });

  it('rejects missing users, invalid values and unavailable models without writing', async () => {
    models.getModel.mockResolvedValue(null);
    expect((await controller.getTagModel({} as UserInfoDto)).code).not.toBe(0);
    for (const id of ['', ' ', 'other-account-model']) {
      expect((await controller.updateTagModel(user, { userModelId: id })).code).not.toBe(0);
    }
    expect(configs.setTagModelId).not.toHaveBeenCalled();
  });
});
