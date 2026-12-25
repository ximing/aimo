import { util } from '@kit.ArkTS'
import { fileIo } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { api } from '../core/Api'

interface AvatarResult {
  avatar: string
}

export async function chooseAvatar(): Promise<string> {
  try {
    const picker = new photoAccessHelper.PhotoViewPicker()
    const photos = await picker.select({
      MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE,
      maxSelectNumber: 1,
      isEditSupported: true
    })
    return photos.photoUris[0] || ''
  } catch {
    throw new Error('无法打开相册，请稍后重试')
  }
}

async function orient(source: image.ImageSource, pixels: image.PixelMap): Promise<void> {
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

// Match the circular ImageFit.Cover preview. Re-encode only the pixels to avoid
// uploading the original photo's GPS metadata or a full-resolution camera image.
async function squareJpeg(uri: string, path: string): Promise<void> {
  let input: fileIo.File | undefined
  let source: image.ImageSource | undefined
  let pixels: image.PixelMap | undefined
  let packer: image.ImagePacker | undefined
  let output: fileIo.File | undefined
  try {
    input = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY)
    source = image.createImageSource(input.fd)
    const info = await source.getImageInfo()
    const w = info.size.width
    const h = info.size.height
    if (w < 1 || h < 1) throw new Error('无法读取这张照片')
    const scale = Math.min(1, 600 / Math.min(w, h), 2048 / Math.max(w, h))
    pixels = await source.createPixelMap({
      desiredSize: { width: Math.max(1, Math.round(w * scale)), height: Math.max(1, Math.round(h * scale)) },
      editable: true
    })
    const size = (await pixels.getImageInfo()).size
    const side = Math.min(size.width, size.height)
    await pixels.crop({
      x: Math.floor((size.width - side) / 2), y: Math.floor((size.height - side) / 2),
      size: { width: side, height: side }
    })
    await orient(source, pixels)
    packer = image.createImagePacker()
    output = await fileIo.open(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC)
    await packer.packToFile(pixels, output.fd, { format: 'image/jpeg', quality: 90 })
  } catch {
    throw new Error('无法处理头像，请更换一张照片')
  } finally {
    if (output) await fileIo.close(output).catch(() => {})
    await packer?.release().catch(() => {})
    await pixels?.release().catch(() => {})
    await source?.release().catch(() => {})
    if (input) await fileIo.close(input).catch(() => {})
  }
}

export async function uploadAvatar(uri: string, cache: string, active: () => boolean): Promise<string> {
  const path = cache + '/avatar-' + util.generateRandomUUID() + '.jpg'
  try {
    await squareJpeg(uri, path)
    if (!active()) throw new Error('已取消上传')
    const result = await api.upload<AvatarResult>('/user/avatar', path, 'avatar.jpg', 'image/jpeg', 'avatar')
    return result.avatar
  } finally {
    await fileIo.unlink(path).catch(() => {})
  }
}
