import { Service } from 'typedi';

import { FeishuChannel, type FeishuChannelConfig } from './feishu.channel.js';
import { PushChannel } from './push-channel.interface.js';

export type ChannelType = 'feishu';

export interface ChannelConfig {
  type: ChannelType;
  webhookUrl?: string;
  secret?: string;
}

/**
 * Channel Factory
 * Creates the appropriate channel adapter based on configuration
 */
@Service()
export class ChannelFactory {
  /**
   * Get a channel instance based on the configuration
   * @param config - The channel configuration
   * @returns A PushChannel instance
   * @throws Error if the channel type is not supported
   */
  getChannel(config: ChannelConfig): PushChannel {
    switch (config.type) {
      case 'feishu': {
        if (!config.webhookUrl) {
          throw new Error('Feishu webhook URL is required');
        }
        const feishuConfig: FeishuChannelConfig = {
          webhookUrl: config.webhookUrl,
          secret: config.secret,
        };
        return new FeishuChannel(feishuConfig);
      }

      default: {
        throw new Error(`Unsupported channel type: ${(config as any).type}`);
      }
    }
  }
}
