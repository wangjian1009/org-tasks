import { AbilityConstant, ConfigurationConstant, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { ConsentWindowAbility } from './ConsentWindowAbility'
import { ShareLocationRequest } from '../services/SharedLocationService'

export default class ShareLocationAbility extends ConsentWindowAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    super.onCreate(want, launchParam)
    try { this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK) }
    catch (error) { console.error('设置应用深色模式失败') }
  }

  protected receiveWant(want: Want): void {
    const request: ShareLocationRequest = {
      title: typeof want.parameters?.title === 'string' ? want.parameters.title : '',
      url: typeof want.parameters?.url === 'string' ? want.parameters.url : ''
    }
    AppStorage.setOrCreate('shareLocationRequest', request)
  }

  protected async openWindow(stage: window.WindowStage): Promise<void> {
    try {
      await stage.loadContent('pages/ShareLocation')
      stage.getMainWindowSync().setWindowBackgroundColor('#2D2C2B')
    } catch (error) { console.error('初始化应用窗口失败') }
  }
}
