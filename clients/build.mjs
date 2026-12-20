import { build } from 'esbuild'
import { mkdir, copyFile, writeFile, readFile, rm } from 'node:fs/promises'
import pngToIco from 'png-to-ico'

const icon = '../UniOTP/Assets.xcassets/AppIcon.appiconset/Frame 1.png'
await rm('dist/web', { recursive: true, force: true })
await mkdir('dist/web', { recursive: true })
await mkdir('dist/res/drawable-nodpi', { recursive: true })
await copyFile(icon, 'dist/res/drawable-nodpi/uniotp.png')
await writeFile('dist/UniOTP.ico', await pngToIco(icon))
await copyFile(icon, 'dist/web/icon.png')
for (const file of ['index.html', 'style.css']) await copyFile('web/' + file, 'dist/web/' + file)
const notices = await Promise.all(['jsqr', 'lucide'].map(async name =>
  name + '\n' + await readFile('node_modules/' + name + '/LICENSE', 'utf8')))
await writeFile('dist/web/licenses.txt', notices.join('\n\n'))
await build({ entryPoints: ['web/main.ts'], outfile: 'dist/web/main.js', bundle: true, minify: true, target: 'chrome99' })
