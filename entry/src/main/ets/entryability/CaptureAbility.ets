import { AbilityConstant, ConfigurationConstant, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { ConsentWindowAbility } from './ConsentWindowAbility'
import { captureRequest } from '../services/CaptureInput'

export default class CaptureAbility extends ConsentWindowAbility {
  private captureOpen = false

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    super.onCreate(want, launchParam)
    try { this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK) }
    catch (error) { console.error('设置应用深色模式失败') }
  }

  protected receiveWant(want: Want): void {
    const request = captureRequest(want)
    console.info(`捕捉窗口收到启动参数，标题长度：${request.title.length}，语音：${request.voice}`)
    AppStorage.setOrCreate('captureRequest', request)
  }

  onForeground(): void { if (this.captureOpen) AppStorage.setOrCreate('captureVisible', true) }

  onBackground(): void { AppStorage.setOrCreate('captureVisible', false) }

  onWindowStageDestroy(): void {
    this.captureOpen = false
    AppStorage.setOrCreate('captureVisible', false)
    super.onWindowStageDestroy()
  }

  protected async openWindow(stage: window.WindowStage): Promise<void> {
    try {
      const mainWindow = stage.getMainWindowSync()
      this.captureOpen = true
      AppStorage.setOrCreate('captureVisible', true)
      await stage.loadContent('pages/Capture')
      // UIContent 创建后才允许设置透明背景。
      mainWindow.setWindowBackgroundColor('#00000000')
    } catch (error) { console.error('初始化应用窗口失败') }
  }
}
