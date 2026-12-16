import { picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';

// A stable origin keeps IndexedDB, DOM storage and packaged fonts same-origin.
// Every request in this Web is resolved here, including misses. Never fall back to DNS.
const ORIGIN = 'https://reader.invalid/';
export const LOCAL_PAGE = ORIGIN + 'reader/index.html';

const TYPES: Record<string, string> = {
  'html': 'text/html', 'css': 'text/css', 'js': 'application/javascript', 'txt': 'text/plain',
  'otf': 'font/otf', 'ttf': 'font/ttf', 'woff2': 'font/woff2', 'svg': 'image/svg+xml',
  'png': 'image/png', 'webp': 'image/webp', 'jpg': 'image/jpeg'
};

export function localResponse(context: common.Context, url: string): WebResourceResponse {
  const response = new WebResourceResponse();
  const path = url.split(/[?#]/)[0].slice(ORIGIN.length);
  const mime = TYPES[path.slice(path.lastIndexOf('.') + 1)];
  if (url.startsWith(ORIGIN) && /^reader\/([A-Za-z0-9_-]+\/)*[A-Za-z0-9_.-]+$/.test(path) &&
    !path.includes('..') && typeof mime === 'string') {
    try {
      const bytes = context.resourceManager.getRawFileContentSync(path);
      response.setResponseData(bytes.buffer as ArrayBuffer);
      response.setResponseMimeType(mime);
      response.setResponseEncoding('utf-8');
      response.setResponseCode(200);
      response.setReasonMessage('OK');
      return response;
    } catch {
      // Missing assets stay offline.
    }
  }
  response.setResponseCode(404);
  response.setReasonMessage('Not Found');
  response.setResponseMimeType('text/plain');
  response.setResponseData('资源未找到');
  return response;
}

export async function chooseBooks(context: common.Context, result: FileSelectorResult): Promise<void> {
  let selected: string[] = [];
  try {
    const options = new picker.DocumentSelectOptions();
    options.fileSuffixFilters = ['电子书|.txt,.epub'];
    options.maxSelectNumber = 500;
    selected = await new picker.DocumentViewPicker(context).select(options);
  } catch {
    // A cancelled picker must also release the pending input callback.
  }
  result.handleFileList(selected);
}
