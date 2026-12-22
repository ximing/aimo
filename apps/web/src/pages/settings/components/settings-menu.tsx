import { NavLink } from 'react-router';
import {
  User,
  Import,
  Download,
  Info,
  Bell,
  Monitor,
  Bot,
  BrainCircuit,
  Tag,
  Key,
} from 'lucide-react';

import type { DesktopCard } from '../use-desktop-card';

export const SettingsMenu = ({ desktop }: { desktop: DesktopCard }) => {
  const menuItems: Array<{ id: string; label: string; icon: React.ReactNode; to: string }> = [
    {
      id: 'account',
      label: '账户设置',
      icon: <User className="w-5 h-5" />,
      to: '/settings/account',
    },
    {
      id: 'desktop',
      label: '桌面小组件',
      icon: <Monitor className="w-5 h-5" />,
      to: '/settings/desktop',
    },
    {
      id: 'push-rules',
      label: '推送规则',
      icon: <Bell className="w-5 h-5" />,
      to: '/settings/push-rules',
    },
    {
      id: 'spaced-repetition',
      label: '间隔重复',
      icon: <BrainCircuit className="w-5 h-5" />,
      to: '/settings/spaced-repetition',
    },
    {
      id: 'models',
      label: '大模型设置',
      icon: <Bot className="w-5 h-5" />,
      to: '/settings/models',
    },
    {
      id: 'tags',
      label: '标签设置',
      icon: <Tag className="w-5 h-5" />,
      to: '/settings/tags',
    },
    {
      id: 'import',
      label: '数据导入',
      icon: <Import className="w-5 h-5" />,
      to: '/settings/import',
    },
    {
      id: 'export',
      label: '数据导出',
      icon: <Download className="w-5 h-5" />,
      to: '/settings/export',
    },
    {
      id: 'api-tokens',
      label: 'API Token',
      icon: <Key className="w-5 h-5" />,
      to: '/settings/api-tokens',
    },
    {
      id: 'about',
      label: '关于',
      icon: <Info className="w-5 h-5" />,
      to: '/settings/about',
    },
  ];

  return (
    <aside className="w-[232px] flex-shrink-0 overflow-y-auto px-4 py-6">
      <h2 className="text-lg font-semibold text-gray-900 dark:text-gray-50 mb-6 px-3">设置</h2>
      <nav className="space-y-1">
        {menuItems.map((item) => (
          <NavLink
            key={item.id}
            to={item.to}
            className={({ isActive }) =>
              `w-full flex items-center gap-3 px-3 py-2.5 rounded-lg text-sm font-medium transition-colors ${
                isActive
                  ? 'bg-primary-100 dark:bg-primary-900/30 text-primary-600 dark:text-primary-400'
                  : 'text-gray-700 dark:text-gray-300 hover:bg-gray-100 dark:hover:bg-dark-700'
              }`
            }
          >
            {item.icon}
            <span>{item.label}</span>
            {item.id === 'desktop' && (
              <span
                className={`ml-auto rounded-full px-2 py-0.5 text-xs ${desktop.state === 'enabled' ? 'bg-primary-100 text-primary-700 dark:bg-primary-900/40 dark:text-primary-300' : 'bg-gray-100 text-gray-500 dark:bg-dark-700 dark:text-gray-300'}`}
              >
                {desktop.state === 'unavailable' ? 'Mac' : desktop.text}
              </span>
            )}
          </NavLink>
        ))}
      </nav>
    </aside>
  );
};
