import { hapTasks, OhosPluginId, OhosHapContext } from '@ohos/hvigor-ohos-plugin';
import { hvigor } from '@ohos/hvigor';

const { preserveAppIcon } = require('../tools/preserve-app-icon.cjs');
const { configureSunshineTest } = require('../tools/sunshine-preview-build.cjs');
const { configurePcClipboard } = require('../tools/pc-clipboard-build.cjs');
const { configurePcHost, prepareDevicePackInfo } = require('../tools/pc-host-build.cjs');
const { configureFeedback } = require('../tools/feedback-build.cjs');
hvigor.afterNodeEvaluate(node => {
  const context = node.getContext(OhosPluginId.OHOS_HAP_PLUGIN) as OhosHapContext | undefined;
  if (context && context.getModuleName() === 'entry') {
    configureSunshineTest(context);
    configurePcClipboard(context);
    configurePcHost(context);
    configureFeedback(context);
  }
  // Preserve the approved opaque source after SDK validation/conversion and
  // before packaging (also covers cached resource tasks on incremental builds).
  // SDK >= 26 runs restool (icon conversion) in `CompileResource`; older SDKs
  // did it inside `ProcessResource`. Hook whichever of the two compiles resources.
  const resourceTask = node.getTaskByName('default@CompileResource')
    ?? node.getTaskByName('default@ProcessResource');
  resourceTask?.afterRun(() => preserveAppIcon(node.getNodePath()));
  node.getTaskByName('default@PackageHap')?.beforeRun(() => {
    preserveAppIcon(node.getNodePath());
    prepareDevicePackInfo(node.getNodePath());
  });
});

export default {
  system: hapTasks, /* Built-in plugin of Hvigor. It cannot be modified. */
  plugins: []       /* Custom plugin to extend the functionality of Hvigor. */
}
