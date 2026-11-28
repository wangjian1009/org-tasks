import { common } from '@kit.AbilityKit'
import { PrivacyConsentActions, PrivacyConsentService } from '../services/PrivacyConsentService'
import { UiColor } from '../ui/Theme'

@Entry({ useSharedStorage: true })
@Component
struct PrivacyConsent {
  @LocalStorageProp('privacyActions') private actions: PrivacyConsentActions | undefined = undefined
  @State private saving: boolean = false
  @State private message: Resource | undefined = undefined
  private active = false

  aboutToAppear(): void { this.active = true }

  aboutToDisappear(): void { this.active = false }

  onBackPress(): boolean {
    if (!this.saving) this.actions?.decline()
    return true
  }

  private async showPolicy(): Promise<void> {
    this.message = undefined
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext | common.UIExtensionContext
      await PrivacyConsentService.openPolicy(context)
    } catch (_) {
      if (this.active) this.message = $r('app.string.privacy_policy_open_failed')
    }
  }

  private async agree(): Promise<void> {
    if (this.saving) return
    this.saving = true
    this.message = undefined
    try {
      await PrivacyConsentService.accept(this.getUIContext().getHostContext()!)
      if (this.active) this.actions?.accept()
    } catch (_) {
      if (this.active) this.message = $r('app.string.privacy_consent_save_failed')
    } finally {
      if (this.active) this.saving = false
    }
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        Text($r('app.string.privacy_consent_title'))
          .fontSize(28).fontWeight(FontWeight.Bold).fontColor(UiColor.text)
          .accessibilityLevel('yes')
        Text($r('app.string.privacy_consent_summary'))
          .fontSize(16).lineHeight(25).fontColor(UiColor.text)
        Button($r('app.string.privacy_policy_title'))
          .id('privacy_policy').fontSize(16).fontColor(UiColor.primary)
          .backgroundColor(Color.Transparent).constraintSize({ minHeight: 44 }).padding(0)
          .enabled(!this.saving).onClick((): void => { this.showPolicy() })
        if (this.message) {
          Text(this.message).fontSize(14).fontColor(UiColor.error).accessibilityLevel('yes')
        }
        Column({ space: 12 }) {
          Button($r('app.string.privacy_consent_agree'))
            .id('privacy_agree').width('100%').constraintSize({ minHeight: 48 })
            .backgroundColor(UiColor.primary).fontColor(UiColor.onPrimary)
            .enabled(!this.saving && this.actions !== undefined).onClick((): void => { this.agree() })
          Button($r('app.string.privacy_consent_decline'))
            .id('privacy_decline').width('100%').constraintSize({ minHeight: 48 })
            .backgroundColor(UiColor.field).fontColor(UiColor.text)
            .enabled(!this.saving).onClick((): void => { this.actions?.decline() })
        }.width('100%')
      }.width('100%').constraintSize({ maxWidth: 440 }).alignItems(HorizontalAlign.Start).padding(24)
    }.width('100%').height('100%').align(Alignment.Center).backgroundColor(UiColor.surface)
  }
}
