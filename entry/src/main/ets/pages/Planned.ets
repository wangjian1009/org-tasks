import { TaskPageContent } from '../components/TaskPageContent'
import { TaskLongPressAction } from '../ui/TaskActionPresentation'
import { PageNavigator } from '../services/PageNavigator'

@Entry({ useSharedStorage: true })
@Component
struct Planned {
  onBackPress(): boolean { PageNavigator.shared.back(this.getUIContext()); return true }

  build() {
    Stack() {
      TaskPageContent({ view: 'planned', pageRoute: 'pages/Planned',
        longPressActions: [TaskLongPressAction.Share, TaskLongPressAction.Copy] })
    }
  }
}
