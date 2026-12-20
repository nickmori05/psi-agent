export type AttachmentDraft = {
  id: string;
  name: string;
  url: string;
  mediaType: string;
  data: string;
  thumbnail?: string;
};

export const SUPPORTED_IMAGE_TYPES = ['image/png', 'image/jpeg', 'image/webp', 'image/gif'] as const;
export const MAX_MESSAGE_IMAGES = 10;

let attachmentSequence = 0;

function nextAttachmentId() {
  attachmentSequence += 1;
  return `attachment-${Date.now()}-${attachmentSequence}`;
}

async function canvasPngBlob(source: CanvasImageSource, width: number, height: number): Promise<Blob | null> {
  const canvas = document.createElement('canvas');
  canvas.width = Math.max(1, Math.round(width));
  canvas.height = Math.max(1, Math.round(height));
  const context = canvas.getContext('2d');
  if (!context) return null;
  context.drawImage(source, 0, 0, canvas.width, canvas.height);
  return await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/png'));
}

async function normalizeImageFile(file: File): Promise<File | null> {
  if (SUPPORTED_IMAGE_TYPES.includes(file.type as (typeof SUPPORTED_IMAGE_TYPES)[number])) return file;
  let bitmap: ImageBitmap | null = null;
  try {
    bitmap = await createImageBitmap(file);
    const blob = await canvasPngBlob(bitmap, bitmap.width, bitmap.height);
    if (blob) {
      const name = file.name.replace(/\.[^.]+$/, '') + '.png';
      return new File([blob], name || 'screenshot.png', { type: 'image/png' });
    }
  } catch { /* try the image element below */ }
  finally {
    bitmap?.close();
  }
  return await new Promise<File | null>((resolve) => {
    const url = URL.createObjectURL(file);
    const image = new Image();
    image.onload = async () => {
      const blob = await canvasPngBlob(image, image.naturalWidth, image.naturalHeight);
      URL.revokeObjectURL(url);
      if (!blob) return resolve(null);
      const name = file.name.replace(/\.[^.]+$/, '') + '.png';
      resolve(new File([blob], name || 'screenshot.png', { type: 'image/png' }));
    };
    image.onerror = () => {
      URL.revokeObjectURL(url);
      resolve(null);
    };
    image.src = url;
  });
}

async function createThumbnail(file: File): Promise<string | undefined> {
  let bitmap: ImageBitmap | null = null;
  try {
    bitmap = await createImageBitmap(file);
    const maxSide = 420;
    const scale = Math.min(1, maxSide / Math.max(bitmap.width, bitmap.height));
    const canvas = document.createElement('canvas');
    canvas.width = Math.max(1, Math.round(bitmap.width * scale));
    canvas.height = Math.max(1, Math.round(bitmap.height * scale));
    const context = canvas.getContext('2d');
    if (!context) return undefined;
    context.fillStyle = '#ffffff';
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
    return canvas.toDataURL('image/jpeg', 0.72);
  } catch {
    return undefined;
  } finally {
    bitmap?.close();
  }
}

function readAsDataUrl(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result ?? ''));
    reader.onerror = () => reject(reader.error ?? new Error('Could not read image'));
    reader.readAsDataURL(file);
  });
}

export async function attachmentFromFile(file: File): Promise<AttachmentDraft | null> {
  if (!file.type.startsWith('image/')) return null;
  try {
    const normalized = await normalizeImageFile(file);
    if (!normalized) return null;
    const dataUrl = await readAsDataUrl(normalized);
    const comma = dataUrl.indexOf(',');
    if (comma < 0) return null;
    return {
      id: nextAttachmentId(),
      name: normalized.name || 'screenshot.png',
      url: URL.createObjectURL(normalized),
      mediaType: normalized.type,
      data: dataUrl.slice(comma + 1),
      thumbnail: await createThumbnail(normalized),
    };
  } catch {
    return null;
  }
}

export async function attachmentsFromFiles(files: Iterable<File>): Promise<AttachmentDraft[]> {
  const drafts = await Promise.all(Array.from(files).map((file) => attachmentFromFile(file)));
  return drafts.filter((draft): draft is AttachmentDraft => Boolean(draft));
}

export function clipboardImageFiles(data: DataTransfer | null): File[] {
  if (!data) return [];
  const files: File[] = [];
  for (const item of Array.from(data.items)) {
    if (item.kind !== 'file' || !item.type.startsWith('image/')) continue;
    const file = item.getAsFile();
    if (file) files.push(file);
  }
  if (files.length > 0) return files;
  return Array.from(data.files).filter((file) => file.type.startsWith('image/'));
}
