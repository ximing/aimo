import { readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
const dir = process.argv[2]
for (const file of ['hvigor/hvigor-config.json5', 'oh-package.json5']) {
  const target = join(dir, file)
  const config = JSON.parse(readFileSync(target, 'utf8'))
  config.modelVersion = '6.0.2'
  writeFileSync(target, JSON.stringify(config, null, 2))
}
const profile = JSON.parse(readFileSync('build-profile.json5', 'utf8'))
profile.app.signingConfigs = []
profile.app.products = [{
  name: 'default', runtimeOS: 'HarmonyOS',
  compatibleSdkVersion: '6.0.2(22)', targetSdkVersion: '6.0.2(22)'
}]
writeFileSync(join(dir, 'build-profile.json5'), JSON.stringify(profile, null, 2))
