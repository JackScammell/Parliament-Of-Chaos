const a = require('../src/app.js')
if (a.add(1, 2) !== 3) { console.error('add failed'); process.exit(1) }
console.log('check ok')
