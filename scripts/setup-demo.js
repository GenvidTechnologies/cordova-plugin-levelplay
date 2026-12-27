'use strict';

// Installs Cordova in demo/ and adds the four plugins from this checkout, as packed
// tarballs, so the demo gets the same files as an npm user.

const { execSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

const root = path.join(__dirname, '..');
const demo = path.join(root, 'demo');
const packed = path.join(demo, 'packed');

const run = (command, cwd) => execSync(command, { cwd, stdio: 'inherit' });

// Google's public sample app ids: https://developers.google.com/admob/android/test-ads
const variables = {
    admob: '--variable ADMOB_ANDROID_APP_ID=ca-app-pub-3940256099942544~3347511713 ' +
        '--variable ADMOB_IOS_APP_ID=ca-app-pub-3940256099942544~1458002511'
};

for (const name of ['node_modules', 'platforms', 'plugins', 'packed', 'package.json', 'package-lock.json']) {
    fs.rmSync(path.join(demo, name), { recursive: true, force: true });
}
fs.mkdirSync(packed);

run('npm init -y --init-type=commonjs', demo);
run('npm install --save-dev cordova@13', demo);

for (const name of ['levelplay', 'admob', 'meta', 'unityads']) {
    const tarball = execSync(`npm pack --silent --pack-destination "${packed}"`, {
        cwd: path.join(root, 'packages', name),
        encoding: 'utf8'
    }).trim().split('\n').pop();
    run(`npx cordova plugin add "file:packed/${tarball}" ${variables[name] || ''}`, demo);
}
