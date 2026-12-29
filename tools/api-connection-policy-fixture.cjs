const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const crypto = require('node:crypto');
const ts = require('C:/Program Files/Huawei/DevEco Studio/tools/ohpm/node_modules/typescript');

module.exports = function loadPolicy(native, storage, canIUse = () => true) {
  const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/service/ApiConnectionPolicy.ets'), 'utf8');
  const script = ts.transpileModule(source, {
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }
  }).outputText;
  const context = { exports: {}, AppStorage: storage, canIUse, require(name) {
    if (name === './RustDeskNapi') return { RustDeskNapi: native };
    if (name === '@kit.ArkTS') return { url: { URL }, util: {
      TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value); } },
      Base64Helper: class {
        decodeSync(value) { return Buffer.from(value, 'base64'); }
        encodeToStringSync(value) { return Buffer.from(value).toString('base64'); }
      }
    } };
    if (name === '@kit.CryptoArchitectureKit') return { cryptoFramework: { createMd(algorithm) {
      const hash = crypto.createHash(algorithm);
      return { updateSync: ({ data }) => hash.update(data), digestSync: () => ({ data: hash.digest() }) };
    } } };
    throw Error(name);
  } };
  vm.runInNewContext(script, context);
  return context.exports.ApiConnectionPolicy;
};
