import { localizedText } from '../ui/LocalizedText'
import { common } from '@kit.AbilityKit'
import { ConfigTransfer } from '../services/ConfigTransfer'
import { addRepository } from '../services/RepositoryNavigation'
import { UiColor } from '../ui/Theme'
import { SettingsRow } from './controls/SettingsRow'

@Component
export struct RepositoryWelcome {
  @State selectingBackup: boolean = false
  private active: boolean = true

  aboutToAppear(): void { this.active = true }
  aboutToDisappear(): void { this.active = false }

  private async importBackup(): Promise<void> {
    if (this.selectingBackup) return
    this.selectingBackup = true
    const context = this.getUIContext().getHostContext()! as common.UIAbilityContext
    let staged = ''
    try {
      let uri: string | undefined = undefined
      try {
        uri = await ConfigTransfer.selectFile(context)
      } catch (_) {
        if (this.active) this.notify(localizedText($r('app.string.text_cannot_select_profile_please_try_again')))
        return
      }
      if (!uri || !this.active) return
      staged = await ConfigTransfer.stageBackup(context, uri)
      // 无仓库提示只在尚未配置用户仓库时出现，导入不覆盖已有配置。
      const warnings = await ConfigTransfer.importBackup(context, staged)
      if (!this.active) return
      if (warnings.length > 0) this.showWarnings(warnings)
      else this.notify(localizedText($r('app.string.text_backup_imported')))
    } catch (error) {
      if (this.active) this.notify((error as Error).message || localizedText($r('app.string.text_backup_import_failed')))
    } finally {
      if (staged) await ConfigTransfer.discardStaged(staged)
      this.selectingBackup = false
    }
  }

  // 待处理项可能有多条，用对话框完整展示，避免 Toast 截断。
  private showWarnings(warnings: string[]): void {
    try {
      this.getUIContext().showAlertDialog({
        title: localizedText($r('app.string.text_needs_processing_after_import')),
        message: warnings.join('\n'),
        autoCancel: true,
        confirm: { value: localizedText($r('app.string.text_ok')), action: (): void => {} }
      })
    } catch (_) { /* 页面退出后不再显示提示。 */ }
  }

  private notify(message: string): void {
    try { this.getUIContext().getPromptAction().showToast({ message }) }
    catch (_) { /* 页面退出后不再显示提示。 */ }
  }

  build() {
    Scroll() {
      Column({ space: 20 }) {
        Text($r('app.string.text_repository_not_configured_yet')).fontSize(18).fontColor(UiColor.secondary)
          .width('100%').textAlign(TextAlign.Center)
        Column({ space: 12 }) {
          Button($r('app.string.text_initialize_a_new_repository')).width('100%').constraintSize({ minHeight: 48 }).borderRadius(12)
            .fontSize(16).backgroundColor(UiColor.primary).fontColor(UiColor.onPrimary)
            .onClick((): void => { addRepository(this.getUIContext(), 'initialize') })
          Column() {
            SettingsRow({ title: localizedText($r('app.string.text_add_remote_repository')), value: 'WebDAV',
              action: (): void => { addRepository(this.getUIContext(), 'remote') } })
            SettingsRow({ title: localizedText($r('app.string.text_import_backup_configuration')), divider: false,
              action: (): void => { this.importBackup() } })
          }.width('100%').backgroundColor(UiColor.container).borderRadius(12).clip(true)
        }.width('100%').enabled(!this.selectingBackup)
      }.width('100%').constraintSize({ maxWidth: 400 }).padding({ left: 24, right: 24, top: 24, bottom: 24 })
    }.width('100%').height('100%').align(Alignment.Center).scrollBar(BarState.Off)
  }
}
