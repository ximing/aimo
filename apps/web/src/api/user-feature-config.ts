import request from '../utils/request';

export interface UserFeatureConfigDto {
  userModelId: string | null;
}

type ConfigResponse = {
  code: number;
  data: UserFeatureConfigDto | null;
};

const path = '/api/v1/user-feature-configs/tag-model';

function readConfig(response: ConfigResponse): UserFeatureConfigDto {
  const config = response?.data;
  if (
    response?.code !== 0 ||
    !config ||
    (config.userModelId !== null && typeof config.userModelId !== 'string')
  ) {
    throw new Error('标签模型配置响应无效');
  }
  return config;
}

export async function getTagModelConfig(signal?: AbortSignal) {
  return readConfig(await request.get<unknown, ConfigResponse>(path, { signal }));
}

export async function updateTagModelConfig(userModelId: string | null) {
  return readConfig(await request.put<unknown, ConfigResponse>(path, { userModelId }));
}
