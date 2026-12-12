// node Scripts/prepare-apple-background.mjs <extracted reference directory>
import {pathToFileURL} from 'node:url'
import {resolve} from 'node:path'
import {writeFileSync} from 'node:fs'
import assert from 'node:assert/strict'
const source = file => pathToFileURL(resolve(process.argv[2],file))
const {buildMesh} = await import(source('mesh.mjs'))
const {table} = await import(source('blur.mjs'))
assert.equal(table.length,821)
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
