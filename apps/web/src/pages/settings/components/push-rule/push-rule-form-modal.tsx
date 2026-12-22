import { NumberField, Select, Switch, TextField } from '@/components/ui/controls';
import { RadioGroup, Radio } from '@headlessui/react';
import { useState, useEffect } from 'react';
import { useService, view } from '@rabjs/react';
import { X } from 'lucide-react';
import type {
  PushRuleDto,
  CreatePushRuleDto,
  UpdatePushRuleDto,
  PushChannelConfigDto,
  PushChannelType,
} from '@aimo/dto';
import { PushRuleService } from './push-rule.service';

interface PushRuleFormModalProps {
  isOpen: boolean;
  onClose: () => void;
  onSuccess: () => void;
  editRule?: PushRuleDto | null;
}

export const PushRuleFormModal = view(
  ({ isOpen, onClose, onSuccess, editRule }: PushRuleFormModalProps) => {
    const pushRuleService = useService(PushRuleService);

    const [name, setName] = useState('');
    const [pushTime, setPushTime] = useState(9);
    const [contentType, setContentType] = useState<'daily_pick' | 'daily_memos'>('daily_pick');
    const [channelType, setChannelType] = useState<PushChannelType>('meow');
    const [nickname, setNickname] = useState('');
    const [msgType, setMsgType] = useState<'text' | 'html'>('html');
    const [htmlHeight, setHtmlHeight] = useState(500);
    // Feishu specific
    const [webhookUrl, setWebhookUrl] = useState('');
    const [secret, setSecret] = useState('');
    const [enabled, setEnabled] = useState(true);
    const [loading, setLoading] = useState(false);
    const [testing, setTesting] = useState(false);
    const [error, setError] = useState('');
    const [testMessage, setTestMessage] = useState('');

    useEffect(() => {
      if (editRule) {
        setName(editRule.name);
        setPushTime(editRule.pushTime);
        setContentType(editRule.contentType);
        const channel = editRule.channels[0];
        if (channel) {
          setChannelType(channel.type);
          setNickname(channel.nickname || '');
          setMsgType(channel.msgType || 'html');
          setHtmlHeight(channel.htmlHeight || 500);
          setWebhookUrl(channel.webhookUrl || '');
          setSecret(channel.secret || '');
        }
        setEnabled(editRule.enabled);
      } else {
        setName('');
        setPushTime(9);
        setContentType('daily_pick');
        setChannelType('meow');
        setNickname('');
        setMsgType('html');
        setHtmlHeight(500);
        setWebhookUrl('');
        setSecret('');
        setEnabled(true);
      }
      setError('');
    }, [editRule, isOpen]);

    const handleTest = async () => {
      if (!editRule) {
        setTestMessage('请先保存规则后再测试');
        return;
      }

      try {
        setTesting(true);
        setTestMessage('');

        const result = await pushRuleService.testPush(editRule.id);

        if (result.success) {
          setTestMessage('测试消息已发送，请检查是否收到');
        } else {
          setTestMessage(result.message || '测试失败');
        }
      } catch (err) {
        console.error('Test push error:', err);
        setTestMessage('测试失败，请检查配置');
      } finally {
        setTesting(false);
      }
    };

    const handleSubmit = async (e: React.FormEvent) => {
      e.preventDefault();

      if (!name.trim()) {
        setError('请输入规则名称');
        return;
      }

      if (channelType === 'meow') {
        if (!nickname.trim()) {
          setError('请输入推送昵称');
          return;
        }
      } else if (channelType === 'feishu') {
        if (!webhookUrl.trim()) {
          setError('请输入飞书 webhook 地址');
          return;
        }
      }

      const channels: PushChannelConfigDto[] = [];

      if (channelType === 'meow') {
        channels.push({
          type: 'meow',
          nickname: nickname.trim(),
          msgType,
          htmlHeight: msgType === 'html' ? htmlHeight : undefined,
        });
      } else if (channelType === 'feishu') {
        channels.push({
          type: 'feishu',
          webhookUrl: webhookUrl.trim(),
          secret: secret.trim() || undefined,
        });
      }

      try {
        setLoading(true);
        setError('');

        if (editRule) {
          const data: UpdatePushRuleDto = {
            name: name.trim(),
            pushTime,
            contentType,
            channels,
            enabled,
          };
          await pushRuleService.updateRule(editRule.id, data);
        } else {
          const data: CreatePushRuleDto = {
            name: name.trim(),
            pushTime,
            contentType,
            channels,
          };
          await pushRuleService.createRule(data);
        }

        onSuccess();
        onClose();
      } catch (err: unknown) {
        console.error('Failed to save push rule:', err);
        const errorMessage =
          err && typeof err === 'object' && 'msg' in err
            ? (err as { msg?: string }).msg
            : err && typeof err === 'object' && 'message' in err
              ? (err as { message?: string }).message
              : null;
        setError(errorMessage || (editRule ? '更新失败' : '创建失败'));
      } finally {
        setLoading(false);
      }
    };

    if (!isOpen) return null;

    return (
      <div className="fixed inset-0 z-50 flex items-center justify-center">
        <div className="absolute inset-0 bg-black/50" onClick={onClose} />
        <div className="relative bg-white dark:bg-dark-800 rounded-xl shadow-xl w-full max-w-md mx-4">
          <div className="flex items-center justify-between px-6 py-4 border-b border-gray-200 dark:border-dark-700">
            <h2 className="text-lg font-semibold text-gray-900 dark:text-gray-50">
              {editRule ? '编辑推送规则' : '添加推送规则'}
            </h2>
            <button
              onClick={onClose}
              className="p-1 text-gray-500 hover:text-gray-700 dark:text-gray-400 dark:hover:text-gray-200"
            >
              <X className="w-5 h-5" />
            </button>
          </div>

          <form onSubmit={handleSubmit} className="p-6 space-y-4">
            {error && (
              <div className="p-3 text-sm text-red-600 bg-red-50 dark:bg-red-900/20 rounded-lg">
                {error}
              </div>
            )}

            <div>
              <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-1">
                规则名称
              </label>
              <TextField
                type="text"
                value={name}
                onChange={(e) => setName(e.target.value)}
                placeholder="例如：早上推送"
              />
            </div>

            <div>
              <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-1">
                推送时间
              </label>
              <Select
                label="推送时间"
                value={pushTime}
                onChange={setPushTime}
                options={Array.from({ length: 24 }, (_, value) => ({
                  value,
                  label: String(value).padStart(2, '0') + ':00',
                }))}
              />
            </div>

            <div>
              <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-2">
                内容类型
              </label>
              <RadioGroup
                aria-label="内容类型"
                value={contentType}
                onChange={setContentType}
                className="grid grid-cols-2 gap-2"
              >
                {(
                  [
                    { value: 'daily_pick', title: '每日推荐', description: '随机推荐三条笔记' },
                    { value: 'daily_memos', title: '今日笔记', description: '回顾今天的笔记' },
                  ] as const
                ).map((option) => (
                  <Radio
                    key={option.value}
                    value={option.value}
                    className="group flex cursor-pointer items-start gap-2 rounded-lg border border-gray-200 p-3 data-[checked]:border-primary-500 data-[checked]:bg-primary-50 focus-visible:ring-2 focus-visible:ring-primary-500 dark:border-dark-600 dark:data-[checked]:bg-primary-900/20"
                  >
                    <span
                      aria-hidden
                      className="mt-0.5 h-4 w-4 shrink-0 rounded-full border border-gray-300 group-data-[checked]:border-[5px] group-data-[checked]:border-primary-600"
                    />
                    <span className="min-w-0 text-sm text-gray-800 dark:text-gray-100">
                      {option.title}
                      <span className="mt-0.5 block text-xs text-gray-500 dark:text-gray-400">
                        {option.description}
                      </span>
                    </span>
                  </Radio>
                ))}
              </RadioGroup>
            </div>

            <div>
              <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-1">
                推送渠道
              </label>
              <Select<PushChannelType>
                label="推送渠道"
                value={channelType}
                onChange={setChannelType}
                options={[
                  { value: 'meow', label: 'MeoW' },
                  { value: 'feishu', label: '飞书群' },
                ]}
              />
            </div>

            {channelType === 'meow' && (
              <>
                <div>
                  <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-1">
                    推送昵称
                  </label>
                  <TextField
                    type="text"
                    value={nickname}
                    onChange={(e) => setNickname(e.target.value)}
                    placeholder="你的昵称"
                  />
                </div>

                <div>
                  <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-1">
                    消息类型
                  </label>
                  <Select<'text' | 'html'>
                    label="消息类型"
                    value={msgType}
                    onChange={setMsgType}
                    options={[
                      { value: 'html', label: 'HTML' },
                      { value: 'text', label: '纯文本' },
                    ]}
                  />
                </div>

                {msgType === 'html' && (
                  <div>
                    <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-1">
                      HTML 高度
                    </label>
                    <NumberField
                      label="HTML 高度"
                      value={htmlHeight}
                      onChange={setHtmlHeight}
                      min={100}
                      max={1000}
                    />
                  </div>
                )}
              </>
            )}

            {channelType === 'feishu' && (
              <>
                <div>
                  <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-1">
                    Webhook 地址 <span className="text-red-500">*</span>
                  </label>
                  <TextField
                    type="text"
                    value={webhookUrl}
                    onChange={(e) => setWebhookUrl(e.target.value)}
                    placeholder="https://open.feishu.cn/open-apis/bot/v2/hook/xxxxx"
                  />
                </div>

                <div>
                  <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-1">
                    签名密钥 <span className="text-xs text-gray-500">(可选)</span>
                  </label>
                  <TextField
                    type="text"
                    value={secret}
                    onChange={(e) => setSecret(e.target.value)}
                    placeholder="飞书机器人签名密钥"
                  />
                  <p className="mt-1 text-xs text-gray-500">
                    如在飞书机器人设置了签名校验，请填写密钥
                  </p>
                </div>
              </>
            )}

            {editRule && (
              <div>
                <div className="flex items-center gap-2">
                  <Switch
                    label="启用此规则"
                    id="pushRuleEnabled"
                    checked={enabled}
                    onChange={setEnabled}
                  />
                  <label
                    className="text-sm text-gray-700 dark:text-gray-300"
                    htmlFor="pushRuleEnabled"
                  >
                    启用此规则
                  </label>
                </div>
              </div>
            )}

            {testMessage && (
              <div
                className={`p-3 text-sm rounded-lg ${
                  testMessage.includes('成功') || testMessage.includes('已发送')
                    ? 'text-green-600 bg-green-50 dark:bg-green-900/20'
                    : 'text-red-600 bg-red-50 dark:bg-red-900/20'
                }`}
              >
                {testMessage}
              </div>
            )}

            <div className="flex justify-between pt-4">
              <div>
                {editRule && (
                  <button
                    type="button"
                    onClick={handleTest}
                    disabled={testing}
                    className="px-3 py-1.5 text-gray-700 dark:text-gray-300 hover:bg-gray-100 dark:hover:bg-dark-700 rounded-lg transition-colors disabled:opacity-50"
                  >
                    {testing ? '发送中...' : '发送测试'}
                  </button>
                )}
              </div>
              <div className="flex gap-3">
                <button
                  type="button"
                  onClick={onClose}
                  className="px-3 py-1.5 text-gray-700 dark:text-gray-300 hover:bg-gray-100 dark:hover:bg-dark-700 rounded-lg transition-colors"
                >
                  取消
                </button>
                <button
                  type="submit"
                  disabled={loading}
                  className="px-3 py-1.5 bg-primary-600 text-white rounded-lg hover:bg-primary-700 transition-colors disabled:opacity-50"
                >
                  {loading ? '保存中...' : '保存'}
                </button>
              </div>
            </div>
          </form>
        </div>
      </div>
    );
  }
);
