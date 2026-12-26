import { unifiedDataChannel, uniformDataStruct, uniformTypeDescriptor } from '@kit.ArkData';
import { DraftFile, PICK_BATCH } from './EditorData';
import { disposeImport, importFile } from './ImportFiles';

export const droppable: uniformTypeDescriptor.UniformDataType[] = [
  uniformTypeDescriptor.UniformDataType.FILE_URI, uniformTypeDescriptor.UniformDataType.FILE,
  uniformTypeDescriptor.UniformDataType.IMAGE, uniformTypeDescriptor.UniformDataType.VIDEO,
  uniformTypeDescriptor.UniformDataType.AUDIO
];

function recordUri(record: unifiedDataChannel.UnifiedRecord): string {
  if (record.getTypes().includes(uniformTypeDescriptor.UniformDataType.FILE_URI)) {
    const data = record.getEntry(uniformTypeDescriptor.UniformDataType.FILE_URI) as uniformDataStruct.FileUri;
    return data.oriUri;
  }
  switch (record.getType()) {
    case uniformTypeDescriptor.UniformDataType.IMAGE: return (record as unifiedDataChannel.Image).imageUri;
    case uniformTypeDescriptor.UniformDataType.AUDIO: return (record as unifiedDataChannel.Audio).audioUri;
    case uniformTypeDescriptor.UniformDataType.VIDEO: return (record as unifiedDataChannel.Video).videoUri;
    case uniformTypeDescriptor.UniformDataType.FILE: return (record as unifiedDataChannel.File).uri;
    default: return '';
  }
}

export async function dropFiles(filesDir: string, event: DragEvent): Promise<DraftFile[]> {
  let records: unifiedDataChannel.UnifiedRecord[];
  try {
    records = event.getData().getRecords();
  } catch {
    throw new Error('无法获取拖入的文件，请改用文件选择器');
  }
  if (records.length > PICK_BATCH) throw new Error('一次最多拖入 9 个文件，可以分次添加');
  const uris: string[] = [];
  for (const record of records) {
    const uri = recordUri(record);
    if (!uri) throw new Error('请从文件管理器拖入普通文件');
    if (!uris.includes(uri)) uris.push(uri);
  }
  if (!uris.length) throw new Error('没有读到拖入的文件，请重试');
  // Open every grant while the drop event is alive. Preserve the original order.
  const copies = await Promise.all(uris.map((uri: string) =>
    importFile(filesDir, uri).catch((): undefined => undefined)));
  const result: DraftFile[] = [];
  for (const copy of copies) {
    if (copy) result.push(copy);
  }
  if (result.length !== uris.length) {
    for (const file of result) disposeImport(file);
    throw new Error('部分文件无法读取，本次未添加附件，请重新选择');
  }
  return result;
}
