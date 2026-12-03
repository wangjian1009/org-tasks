import { TaskPageContent } from '../components/TaskPageContent'
import { TaskLongPressAction } from '../ui/TaskActionPresentation'
import { PageNavigator } from '../services/PageNavigator'

@Entry({ useSharedStorage: true })
@Component
struct Anytime {
  onBackPress(): boolean { PageNavigator.shared.back(this.getUIContext()); return true }

  build() {
    Stack() {
      TaskPageContent({ view: 'anytime', pageRoute: 'pages/Anytime',
        longPressActions: [TaskLongPressAction.Share, TaskLongPressAction.Copy] })
    }
  }
}
