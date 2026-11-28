import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { PrivacyConsentService, privacyStorage } from '../services/PrivacyConsentService'

export abstract class ConsentWindowAbility extends UIAbility {
  private pendingWant: Want | undefined = undefined
  private ready = false
  private activeStage: window.WindowStage | undefined = undefined

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.pendingWant = want
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    if (this.ready) this.receiveWant(want)
    else this.pendingWant = want
  }

  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    this.activeStage = stage
    const accepted = await PrivacyConsentService.accepted(this.context)
    if (this.activeStage !== stage) return
    try {
      if (accepted) await this.resume(stage)
      else await stage.loadContent('pages/PrivacyConsent', privacyStorage((): void => {
        this.resume(stage).catch((): void => { console.error('初始化应用窗口失败') })
      }, (): void => {
        this.context.terminateSelf().catch((): void => { console.error('退出应用失败') })
      }))
    } catch (_) { console.error('初始化应用窗口失败') }
  }

  onWindowStageDestroy(): void {
    this.activeStage = undefined
    this.ready = false
  }

  protected receiveWant(want: Want): void {}

  protected abstract openWindow(stage: window.WindowStage): Promise<void>

  private async resume(stage: window.WindowStage): Promise<void> {
    if (this.activeStage !== stage || this.ready) return
    this.ready = true
    const want = this.pendingWant
    this.pendingWant = undefined
    if (want) this.receiveWant(want)
    await this.openWindow(stage)
  }
}
