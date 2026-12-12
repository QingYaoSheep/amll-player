// Run at the repository root. Counts identify review candidates only.
import {execFileSync} from 'node:child_process'
const revision = process.argv[2] ?? 'HEAD'
const files = execFileSync('git',['ls-tree','-r',revision],{encoding:'utf8'}).trim().split('\n')
const groups = new Map(), assets = new Map(), sizes = []
const paths = files.map(line=>line.split('\t')[1]).filter(path=>path.endsWith('.swift'))
const batch = execFileSync('git',['cat-file','--batch'],{input:paths.map(p=>revision+':'+p+'\n').join(''),maxBuffer:64*1024*1024})
let offset=0
for (const path of paths) {
  const end=batch.indexOf(10,offset)
  const length=Number(batch.toString('utf8',offset,end).split(' ').at(-1))
  if (!Number.isFinite(length)) throw Error(path)
  const src=batch.toString('utf8',end+1,end+1+length)
  offset=end+2+length
  const key=path.split('/').slice(0,path.startsWith('AMLLPlayer/')?2:1).join('/')
  const row=groups.get(key)??{files:0,lines:0,tasks:0,clocks:0}
  row.files++; row.lines+=src.split('\n').length
  row.tasks+=src.match(/\bTask(?:\.detached)?\s*[({]/g)?.length??0
  row.clocks+=src.match(/CADisplayLink\(|Timer\.scheduledTimer|Timer\.publish|addPeriodicTimeObserver/g)?.length??0
  groups.set(key,row); sizes.push({path,bytes:length})
}
for(const entry of files){
  const [meta,path]=entry.split('\t')
  if(!/\.(png|jpg|bin|webp|metallib|ttf|mp3|jpeg)$/i.test(path))continue
  const hash=meta.split(' ').at(-1)
  assets.set(hash,[...assets.get(hash)??[],path])
}
console.table(Object.fromEntries(groups))
console.table(sizes.sort((a,b)=>b.bytes-a.bytes).slice(0,8))
console.log('Identical assets',Array.from(assets.values()).filter(list=>list.length>1))
