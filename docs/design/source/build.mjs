import {parseSVGPath} from '@open-pencil/scene-graph/parse-path'
import {tintedIconPath} from './node_modules/@open-pencil/core/dist/icons/artwork.js'
import {SceneGraph} from '@open-pencil/scene-graph'
import {designJSXRenderer} from '@open-pencil/core/design-jsx'
import {createSFSymbolsProvider} from '@open-pencil/core/icons'
import {fontManager} from '@open-pencil/core/text'
import {exportFigFile} from '@open-pencil/core/io/formats/fig'
import {headlessRenderNodes} from '@open-pencil/core/io/formats/raster'
import {spawnSync} from 'node:child_process'
import fs from 'node:fs'
fontManager.setHostFontLoader(async(f,s)=>{const p=f==='SF Pro'?'/Library/Fonts/SF-Pro.ttf':f==='SF Mono'?`/Library/Fonts/SF-Mono-${(s||'Regular').replace(/\s/g,'')}.otf`:null;if(!p||!fs.existsSync(p))return null;const b=fs.readFileSync(p);return b.buffer.slice(b.byteOffset,b.byteOffset+b.length)})
const missing=new Set()
const base=createSFSymbolsProvider(null)
const icons={...base,icons:async(names,size)=>{const m=new Map();const want=names.filter(n=>n.startsWith('sf-symbols:')).map(n=>n.slice(11));const o=JSON.parse(spawnSync('./sym',{input:JSON.stringify({names:want,size}),maxBuffer:1e9}).stdout.toString());
 for(const n of want){if(!o[n]){missing.add(n);continue}m.set('sf-symbols:'+n,{prefix:'sf-symbols',name:n,width:size,height:size,paths:(['iphone','laptopcomputer'].includes(n)?o[n].paths.slice(-1):o[n].paths).map(p=>tintedIconPath(parseSVGPath(p.d,p.rule),p.opacity))})}return m}}
const R=designJSXRenderer(icons), g=new SceneGraph()
const only=process.argv[2]?.split(',')
const pages=JSON.parse(fs.readFileSync('pages.json')); const out=process.env.OUT||'out'; fs.mkdirSync(out,{recursive:true})
let first=true; const roots=[]
for(const p of pages){ let page=first?g.getPages()[0]:g.addPage(p.name); if(first){ if(g.updateNode) g.updateNode(page.id,{name:p.name}); first=false }
  const jsx=p.files.map(f=>fs.readFileSync(f,'utf8')).join('\n'); const t=Date.now()
  const r=await R.renderJSX(g,jsx,{x:0,y:0,parentId:page.id}); console.log(p.name,(Date.now()-t)+'ms',r.flatMap(x=>x.warnings||[]).slice(0,5)); roots.push([p,page,r]) }
if(missing.size)console.log('MISSING ICONS',[...missing])
for(const [p,page,r] of roots){ if(only&&!only.includes(p.slug))continue; for(const x of r){ const n=g.getNode(x.id); const k=Math.min(1,(+process.env.EDGE||2400)/Math.max(n.width,n.height)); const b=await headlessRenderNodes(g,page.id,[x.id],{scale:k,format:'PNG'}); fs.writeFileSync(`${out}/${p.slug}.png`,b); console.log(p.slug,n.width,n.height) } }
fs.writeFileSync(`${out}/design.fig`,await exportFigFile(g)); console.log('saved',fs.statSync(`${out}/design.fig`).size); process.exit(0)
