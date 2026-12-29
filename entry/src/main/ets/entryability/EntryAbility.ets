import { UIAbility } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(stage: window.WindowStage): void {
    try {
      stage.loadContent('pages/Index', (err) => {
        if (err && err.code) hilog.error(0, 'Aster', 'Failed to open workspace, code %{public}d', err.code);
      });
    } catch (_) { hilog.error(0, 'Aster', 'Failed to load the main window'); }
  }
}
