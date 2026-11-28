// 模块级 hvigorfile
import { hvigor } from '@ohos/hvigor';
import { hapTasks, OhosAppContext, OhosHapContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';
import { resolve } from 'node:path';

const prepareHelp = require('../scripts/prepare-help.cjs');
prepareHelp(resolve(__dirname, '../app-docs'), resolve(__dirname, 'src/main/resources/rawfile/app-docs'),
  resolve(__dirname, '../AppScope/app.json5'));

export default {
  system: hapTasks,
  plugins: [{
    pluginId: 'private-entry',
    apply(node) {
      hvigor.nodesEvaluated(() => {
        const app: OhosAppContext = hvigor.getRootNode().getContext(OhosPluginId.OHOS_APP_PLUGIN);
        if (app.getCurrentProduct().getProductName() !== 'private') return;
        const hap: OhosHapContext = node.getContext(OhosPluginId.OHOS_HAP_PLUGIN);
        const manifest = hap.getModuleJsonOpt();
        const ability = manifest.module.abilities?.find(item => item.name === 'EntryAbility');
        if (!ability) throw new Error('找不到 EntryAbility');
        ability.srcEntry = './ets/entryability/PrivateEntryAbility.ets';
        hap.setModuleJsonOpt(manifest);
      });
    }
  }]
}
