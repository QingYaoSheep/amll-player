// Create explicit devices instead of relying on the runner's prebuilt inventory.
const { execFileSync } = require('node:child_process');
const { appendFileSync } = require('node:fs');

function selectRuntime(runtimes, major = process.env.CI_IOS_MAJOR || '27') {
  const targetMajor = String(major || '27').split('.')[0];
  const references = ['iPhone-16-Pro', 'iPad-Pro-13-inch-M4-8GB']
    .map(name => `com.apple.CoreSimulator.SimDeviceType.${name}`);
  const candidates = runtimes.filter(runtime => runtime.isAvailable &&
    runtime.identifier.startsWith('com.apple.CoreSimulator.SimRuntime.iOS-') &&
    runtime.version.split('.')[0] === targetMajor &&
    references.every(identifier => runtime.supportedDeviceTypes?.some(type => type.identifier === identifier)));
  candidates.sort((a, b) => b.version.localeCompare(a.version, 'en', { numeric: true }));
  if (!candidates.length) throw new Error(`No available iOS ${targetMajor} simulator runtime compatible with both reference devices; install it before testing.`);
  return candidates[0].identifier;
}

if (require.main === module) {
  const simctl = (...args) => execFileSync('xcrun', ['simctl', ...args], { encoding: 'utf8' }).trim();
  const major = process.env.CI_IOS_MAJOR || execFileSync('xcrun', ['--sdk', 'iphonesimulator', '--show-sdk-version'], { encoding: 'utf8' }).trim().split('.')[0] || '27';
  const runtime = selectRuntime(JSON.parse(simctl('list', 'runtimes', '--json')).runtimes, major);
  const types = JSON.parse(simctl('list', 'devicetypes', '--json')).devicetypes;
  for (const [key, name] of [['CI_IPHONE_UDID', 'iPhone 16 Pro'], ['CI_IPAD_UDID', 'iPad Pro 13-inch (M4)']]) {
    const type = types.find(value => value.name === name);
    if (!type) throw new Error(`Required simulator type is unavailable: ${name}`);
    const udid = simctl('create', `AMLL CI ${name}`, type.identifier, runtime);
    appendFileSync(process.env.GITHUB_ENV, `${key}=${udid}\n`);
    console.log(`${name}: ${udid} (${runtime})`);
  }
}

module.exports = { selectRuntime };
