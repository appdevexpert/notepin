import fs from 'node:fs'
import * as F from '@open-pencil/core/io/formats/fig'
import {fontManager} from '@open-pencil/core/text'
import {headlessRenderNodes} from '@open-pencil/core/io/formats/raster'
fontManager.setHostFontLoader(async(f,s)=>{const p=f==='SF Pro'?'/Library/Fonts/SF-Pro.ttf':f==='SF Mono'?`/Library/Fonts/SF-Mono-${(s||'Regular').replace(/\s/g,'')}.otf`:null;if(!p||!fs.existsSync(p))return null;const b=fs.readFileSync(p);return b.buffer.slice(b.byteOffset,b.byteOffset+b.length)})
const b=fs.readFileSync(process.argv[2]); const g=await F.parseFigFile(b.buffer.slice(b.byteOffset,b.byteOffset+b.length))
for(const p of g.getPages()){const k=g.getNode(p.id).childIds;console.log(p.name,k.length);if(p.name.startsWith('1 ')){const r=await headlessRenderNodes(g,p.id,k,{scale:1,format:'PNG'});fs.writeFileSync('rt.png',r)}}
process.exit(0)
