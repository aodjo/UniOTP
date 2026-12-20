import { build } from 'esbuild'
import { mkdir, copyFile, writeFile, readFile, rm } from 'node:fs/promises'
import pngToIco from 'png-to-ico'

const icon = '../UniOTP/Assets.xcassets/AppIcon.appiconset/Frame 1.png'
await mkdir('dist/res/drawable-nodpi', { recursive: true })
await copyFile(icon, 'dist/res/drawable-nodpi/uniotp.png')
await writeFile('dist/UniOTP.ico', await pngToIco(icon))
const notices = await Promise.all(['jsqr', 'lucide'].map(async name =>
  name + '\n' + await readFile('node_modules/' + name + '/LICENSE', 'utf8')))
const shell = await readFile('web/index.html', 'utf8')
const base = await readFile('web/style.css', 'utf8')
for (const android of [false, true]) {
  const dir = android ? 'dist/android/' : 'dist/web/'
  await rm(dir, {recursive:true, force:true})
  await mkdir(dir, {recursive:true})
  const markup = await readFile(android ? 'web/android/screen.html' : 'web/windows.html', 'utf8')
  const theme = android ? await readFile('web/android/style.css', 'utf8') : ''
  await writeFile(dir + 'index.html', shell.replace('  <!-- platform -->\n', markup))
  await writeFile(dir + 'style.css', base + theme)
  await copyFile(icon, dir + 'icon.png')
  await writeFile(dir + 'licenses.txt', notices.join('\n\n'))
  await build({entryPoints:['web/main.ts'], outfile:dir + 'main.js', bundle:true,
    minify:true, target:'chrome99', define:{ ANDROID: String(android) }})
}
