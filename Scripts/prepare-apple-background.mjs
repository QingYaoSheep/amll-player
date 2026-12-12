// node Scripts/prepare-apple-background.mjs <extracted reference directory>
import {pathToFileURL} from 'node:url'
import {resolve} from 'node:path'
import {readFileSync,writeFileSync} from 'node:fs'
import assert from 'node:assert/strict'
const source = file => pathToFileURL(resolve(process.argv[2],file))
const {buildMesh} = await import(source('mesh.mjs'))
const {table} = await import(source('blur.mjs'))
assert.equal(table.length,821)
// FUN_1401dc170 takes the reconstruction coefficient at record + 0x128.
// The reference's blurPlan only unpacks downsampling and core weights.
const rows=JSON.parse(readFileSync(source('blur-table.json')))
for (const [i,kernel] of table.entries()) {
  const value=Buffer.alloc(4)
  value.writeUInt32LE(rows[i].wordsLE[(0x128-16)/4])
  kernel.alpha=value.readFloatLE()
  assert(Number.isFinite(kernel.alpha))
}
const meshes=[]
for (const wide of [false,true]) {
  for(let variant=0;variant<5;variant++){
    const {vertices,side}=buildMesh(wide,variant)
    const points=vertices.flat(2)
    assert.equal(points.length,side*side*6)
    assert(points.every(Number.isFinite))
    meshes.push(Buffer.from(new Float32Array(points).buffer))
  }
}
writeFileSync('AMLLPlayer/Resources/BlossomMeshes.bin',Buffer.concat(meshes))
writeFileSync('AMLLPlayer/Resources/BlossomBlur.json',JSON.stringify(table)+'\n')
