import {build} from 'esbuild'
import {mkdir,copyFile,readFile,writeFile} from 'node:fs/promises'
import path from 'node:path'

const dir=process.argv[2] || 'build/浮笺.app/Contents/Resources'
await mkdir(dir,{recursive:true})
const {metafile}=await build({
  entryPoints:['Web/app.js'],outfile:dir+'/app.js',bundle:true,minify:true,metafile:true,
  target:['safari16.4'],legalComments:'eof',define:{'process.env.NODE_ENV':'"production"'}
})
for (const file of ['index.html','note.css']) await copyFile('Web/'+file,dir+'/'+file)
const sources = new Set()
for (const source of Object.keys(metafile.inputs)) {
  const match=source.match(/^node_modules\/((?:@[^/]+\/)?[^/]+)/)
  if(match) sources.add(match[1])
}
let text=''
for(const name of [...sources].sort()) {
  const root=path.join('node_modules',name)
  for(const filename of ['LICENSE','LICENSE.md','LICENSE.txt','license']) {
    try {text+='\n'+name+'\n'+await readFile(path.join(root,filename),'utf8')+'\n';break} catch {}
  }
}
await writeFile(dir+'/ThirdPartyNotices.txt',text)
