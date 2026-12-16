import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';

const DOMAIN = 0x0001;

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'YuanYue', 'EntryAbility onCreate');
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'YuanYue', 'EntryAbility onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.getMainWindow().then(async (mainWindow: window.Window) => {
      await mainWindow.setWindowLayoutFullScreen(false);
      return mainWindow.setWindowSystemBarProperties({
        statusBarColor: '#EDEBE6', statusBarContentColor: '#182825',
        navigationBarColor: '#EDEBE6', navigationBarContentColor: '#182825'
      });
    }).catch(() => {
      hilog.warn(DOMAIN, 'YuanYue', 'Using default system bars');
    });
    windowStage.loadContent('pages/Index', (error) => {
      if (error.code) {
        hilog.error(DOMAIN, 'YuanYue', 'loadContent failed: %{public}s', JSON.stringify(error));
      }
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, 'YuanYue', 'WindowStage destroyed');
  }

  onForeground(): void {
    hilog.info(DOMAIN, 'YuanYue', 'EntryAbility onForeground');
  }

  onBackground(): void {
    hilog.info(DOMAIN, 'YuanYue', 'EntryAbility onBackground');
  }
}
