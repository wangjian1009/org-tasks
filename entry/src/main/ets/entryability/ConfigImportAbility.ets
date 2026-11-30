import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { fileUri } from '@kit.CoreFileKit'
import { BACKUP_FILE_EXTENSION } from '../services/ConfigTransfer'

// 系统文件管理用我的待办打开备份时，把 URI 交给主窗口执行同一导入流程。
export default class ConfigImportAbility extends UIAbility {
  private importUri: string = ''

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void { this.readWant(want) }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void { this.readWant(want) }

  private readWant(want: Want): void {
    if (want.action === 'ohos.want.action.viewData' && want.uri?.startsWith('file://')) {
      try {
        const file = new fileUri.FileUri(want.uri)
        if (file.host && file.host !== this.context.abilityInfo.bundleName &&
          file.name.toLowerCase().endsWith(BACKUP_FILE_EXTENSION)) {
          this.importUri = want.uri
        }
      } catch (_) { /* 无效入口由主窗口忽略。 */ }
    }
  }

  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    try {
      await this.context.startAbility({
        bundleName: this.context.abilityInfo.bundleName,
        abilityName: 'EntryAbility',
        parameters: { backupImportUri: this.importUri }
      })
    } catch (_) { console.error('打开我的待办主窗口失败') }
    try { await this.context.terminateSelf() }
    catch (_) { console.error('关闭备份导入窗口失败') }
  }
}
