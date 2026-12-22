import { Outlet } from 'react-router';
import { view } from '@rabjs/react';
import { Layout } from '../../components/layout';
import { useDesktopCard } from './use-desktop-card';
import { SettingsMenu } from './components/settings-menu';

export type SettingsTab = 'account' | 'import' | 'export' | 'about';

export const SettingsPage = view(() => {
  const desktop = useDesktopCard();
  return (
    <Layout>
      <div className="flex-1 overflow-hidden flex justify-center w-full">
        <div className="w-full max-w-[1200px] h-full flex">
          {/* Left Sidebar Menu */}
          <SettingsMenu desktop={desktop} />

          {/* Right Content Area */}
          <div className="min-w-0 flex-1 overflow-y-auto bg-gray-50 dark:bg-dark-900">
            <div className="py-6 lg:px-8 xl:px-12">
              <Outlet context={desktop} />
            </div>
          </div>
        </div>
      </div>
    </Layout>
  );
});
