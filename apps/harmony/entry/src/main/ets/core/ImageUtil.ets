import { fileIo } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { util } from '@kit.ArkTS'

export interface CompressedPhoto {
  path: string
  name: string
  mime: string
  changed: boolean
}

const COMPRESSIBLE_MIMES: string[] = [
  'image/jpeg',
  'image/png',
  'image/heic',
  'image/heif',
  'image/webp',
  'image/bmp'
]

export async function orientPixelMap(source: image.ImageSource, pixels: image.PixelMap): Promise<void> {
  let value: string
  try {
    value = await source.getImageProperty(image.PropertyKey.ORIENTATION)
  } catch {
    return // The source has no EXIF orientation.
  }
  if (value === 'Bottom-right' || value === '3') await pixels.rotate(180)
  if (value === 'Left-bottom' || value === '8') await pixels.rotate(270)
  if (['Left-top', 'Right-top', 'Right-bottom', '5', '6', '7'].includes(value)) await pixels.rotate(90)
  if (['Top-right', 'Left-top', '2', '5'].includes(value)) await pixels.flip(true, false)
  if (['Bottom-left', 'Right-bottom', '4', '7'].includes(value)) await pixels.flip(false, true)
}

export function computePhotoScale(w: number, h: number): number {
  if (w < 1 || h < 1) return 1
  const shortEdge = Math.min(w, h)
  const longEdge = Math.max(w, h)
  const aspect = longEdge / Math.max(1, shortEdge)
  if (aspect > 3) {
    return Math.min(1, 1440 / shortEdge, Math.sqrt(8000000 / Math.max(1, w * h)))
  }
  return Math.min(1, 2048 / longEdge)
}

function replaceExt(name: string, ext: string): string {
  const index = name.lastIndexOf('.')
  if (index <= 0) return name + ext
  return name.substring(0, index) + ext
}

export async function compressPhoto(sourcePath: string, name: string, mime: string, targetDir: string): Promise<CompressedPhoto> {
  const unchanged: CompressedPhoto = { path: sourcePath, name: name, mime: mime, changed: false }
  const lowerMime = (mime || '').toLowerCase()
  if (!COMPRESSIBLE_MIMES.includes(lowerMime) || !sourcePath || !targetDir) {
    return unchanged
  }

  let input: fileIo.File | undefined
  let source: image.ImageSource | undefined
  let pixels: image.PixelMap | undefined
  let packer: image.ImagePacker | undefined
  let output: fileIo.File | undefined
  let outPath: string = ''
  let kept: boolean = false

  try {
    input = await fileIo.open(sourcePath, fileIo.OpenMode.READ_ONLY)
    source = image.createImageSource(input.fd)
    const frames = await source.getFrameCount().catch((): number => 1)
    if (frames > 1) return unchanged

    const info = await source.getImageInfo()
    const w = info.size.width
    const h = info.size.height
    if (w < 1 || h < 1) return unchanged

    const alphaType = info.alphaType
    const stat = await fileIo.stat(input.fd)
    const ori = await source.getImageProperty(image.PropertyKey.ORIENTATION).catch((): string => '')
    const normalOrientation = !ori || ori === '1' || ori === 'Top-left'

    const shortEdge = Math.min(w, h)
    const longEdge = Math.max(w, h)
    const aspect = longEdge / Math.max(1, shortEdge)

    const keepPng = lowerMime === 'image/png' && alphaType !== image.AlphaType.OPAQUE
    if (aspect > 3) {
      if (stat.size < 2 * 1024 * 1024 && normalOrientation &&
        (lowerMime === 'image/jpeg' || lowerMime === 'image/png')) {
        return unchanged
      }
    } else if ((lowerMime === 'image/jpeg' || keepPng) && longEdge <= 2048 && stat.size < 300 * 1024 && normalOrientation) {
      return unchanged
    }

    const scale = computePhotoScale(w, h)
    pixels = await source.createPixelMap({
      desiredSize: {
        width: Math.max(1, Math.round(w * scale)),
        height: Math.max(1, Math.round(h * scale))
      },
      editable: true
    })
    await orientPixelMap(source, pixels)

    const outMime = keepPng ? 'image/png' : 'image/jpeg'
    const ext = keepPng ? '.png' : '.jpg'
    outPath = targetDir + '/aimo-asset-' + util.generateRandomUUID() + ext
    packer = image.createImagePacker()
    output = await fileIo.open(outPath, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC)
    const options: image.PackingOption = keepPng
      ? { format: 'image/png', quality: 90 }
      : { format: 'image/jpeg', quality: 80, backgroundColor: 0xFFFFFF }
    await packer.packToFile(pixels, output.fd, options)
    const outSize = (await fileIo.stat(output.fd)).size

    const mustConvert = lowerMime === 'image/heic' || lowerMime === 'image/heif' || lowerMime === 'image/bmp'
    if (!mustConvert && normalOrientation && scale === 1 && outSize >= stat.size) {
      return unchanged
    }

    const updatedName = outMime === lowerMime ? name : replaceExt(name, ext)
    kept = true
    return { path: outPath, name: updatedName, mime: outMime, changed: true }
  } catch {
    return unchanged
  } finally {
    if (output) await fileIo.close(output).catch(() => {})
    await packer?.release().catch(() => {})
    await pixels?.release().catch(() => {})
    await source?.release().catch(() => {})
    if (input) await fileIo.close(input).catch(() => {})
    if (!kept && outPath) await fileIo.unlink(outPath).catch(() => {})
  }
}
