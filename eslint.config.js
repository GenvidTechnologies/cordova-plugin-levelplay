'use strict';

const js = require('@eslint/js');
const globals = require('globals');

module.exports = [
    { ignores: ['demo/'] },
    js.configs.recommended,
    { languageOptions: { sourceType: 'commonjs', globals: globals.node } }
];
