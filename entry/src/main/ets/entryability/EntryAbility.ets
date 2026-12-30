import { UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';

export default class EntryAbility extends UIAbility {
  private invitation(want: Want): void {
    const uri = want.uri ?? '';
    if (uri.startsWith('aster://pair?')) AppStorage.setOrCreate('asterInvitation', uri);
  }
  onCreate(want: Want): void { this.invitation(want); }
  onNewWant(want: Want): void { this.invitation(want); }
  onWindowStageCreate(stage: window.WindowStage): void {
    try {
      stage.loadContent('pages/Index', (err) => {
        if (err && err.code) hilog.error(0, 'Aster', 'Failed to open workspace, code %{public}d', err.code);
      });
    } catch (_) { hilog.error(0, 'Aster', 'Failed to load the main window'); }
  }
}
