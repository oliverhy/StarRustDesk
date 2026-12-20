const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const crypto = require('node:crypto');
const ts = require('C:/Program Files/Huawei/DevEco Studio/tools/ohpm/node_modules/typescript');

// Use the app's exact legacy-scope and endpoint rules. Only the network label
// and the host APIs differ in these offline address-book fixtures.
function editing(network = () => 'scope-test') {
  const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/model/SavedConnectionEditing.ets'), 'utf8');
  const context = { exports: {}, require: name => {
    if (name === '@kit.ArkTS') return { util: { TextEncoder: class {
      encodeInto(value) { return new TextEncoder().encode(value); }
    } } };
    if (name === '@kit.CryptoArchitectureKit') return { cryptoFramework: { createMd(name) {
      const md = crypto.createHash(name);
      return { updateSync: ({ data }) => md.update(data), digestSync: () => ({ data: md.digest() }) };
    } } };
    throw Error(name);
  } };
  vm.runInNewContext(ts.transpileModule(source, { compilerOptions: {
    target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS
  } }).outputText, context);
  context.exports.SavedConnectionEditing.network = network;
  return context.exports;
}

function commit(options, faults = {}) {
  return (keys, before, after) => {
    faults.beforeCommit?.();
    if (keys.some((key, i) => (options.get(key) || '') !== before[i])) return -3;
    if (keys.includes(faults.failKey)) return -2;
    keys.forEach((key, i) => options.set(key, after[i]));
    faults.afterCommit?.();
    return 0;
  };
}

module.exports = { editing, commit };
