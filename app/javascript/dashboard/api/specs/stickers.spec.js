import StickersAPI, {
  STICKER_DELIVERY_TIMEOUT_MS,
  STICKER_REQUEST_TIMEOUT_MS,
  STICKER_UPLOAD_TIMEOUT_MS,
} from '../stickers';
import ApiClient from '../ApiClient';

describe('#StickersAPI', () => {
  it('creates correct instance', () => {
    expect(StickersAPI).toBeInstanceOf(ApiClient);
    expect(StickersAPI).toHaveProperty('get');
    expect(StickersAPI).toHaveProperty('show');
    expect(StickersAPI).toHaveProperty('create');
    expect(StickersAPI).toHaveProperty('update');
    expect(StickersAPI).toHaveProperty('archive');
    expect(StickersAPI).toHaveProperty('unarchive');
    expect(StickersAPI).toHaveProperty('updateSettings');
    expect(StickersAPI).toHaveProperty('deliver');
    expect(StickersAPI).toHaveProperty('saveFromMessage');
  });

  it('uses the stickers resource under the account scope', () => {
    expect(StickersAPI.resource).toBe('stickers');
    expect(StickersAPI.options.accountScoped).toBe(true);
  });

  describe('API calls', () => {
    const originalAxios = window.axios;
    const originalPath = window.location.pathname;
    const axiosMock = {
      get: vi.fn(() => Promise.resolve()),
      post: vi.fn(() => Promise.resolve()),
      patch: vi.fn(() => Promise.resolve()),
    };

    beforeEach(() => {
      window.axios = axiosMock;
      window.history.pushState({}, '', '/app/accounts/42/conversations/7');
    });

    afterEach(() => {
      window.axios = originalAxios;
      window.history.pushState({}, '', originalPath);
      vi.clearAllMocks();
    });

    it('#get and #show pass the request timeout', () => {
      StickersAPI.get({ status: 'active', query: 'ola' });
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/accounts/42/stickers',
        {
          params: { status: 'active', query: 'ola' },
          timeout: STICKER_REQUEST_TIMEOUT_MS,
        }
      );

      StickersAPI.show(3);
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/accounts/42/stickers/3',
        { timeout: STICKER_REQUEST_TIMEOUT_MS }
      );
    });

    it('#create and #update pass upload progress and upload timeout', () => {
      const formData = new FormData();
      const onUploadProgress = vi.fn();

      StickersAPI.create(formData, onUploadProgress);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/stickers',
        formData,
        { onUploadProgress, timeout: STICKER_UPLOAD_TIMEOUT_MS }
      );

      StickersAPI.update(3, formData, onUploadProgress);
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/stickers/3',
        formData,
        { onUploadProgress, timeout: STICKER_UPLOAD_TIMEOUT_MS }
      );
    });

    it('#archive, #unarchive, and #updateSettings call expected endpoints', () => {
      StickersAPI.archive(3);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/stickers/3/archive',
        null,
        { timeout: STICKER_REQUEST_TIMEOUT_MS }
      );

      StickersAPI.unarchive(3);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/stickers/3/unarchive',
        null,
        { timeout: STICKER_REQUEST_TIMEOUT_MS }
      );

      StickersAPI.updateSettings({
        packName: 'PSR Pack',
        packPublisher: 'PSR Team',
      });
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/stickers/settings',
        {
          sticker_settings: {
            pack_name: 'PSR Pack',
            pack_publisher: 'PSR Team',
          },
        },
        { timeout: STICKER_REQUEST_TIMEOUT_MS }
      );
    });

    it('#deliver posts the sticker delivery payload with reply target and timeout', () => {
      StickersAPI.deliver({
        conversationId: 7,
        stickerId: 3,
        attemptKey: 'attempt-1',
        fileVersion: 'blob-1',
        inReplyToId: 99,
      });

      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/conversations/7/sticker_deliveries',
        {
          sticker_delivery: {
            sticker_id: 3,
            attempt_key: 'attempt-1',
            file_version: 'blob-1',
            in_reply_to: 99,
          },
        },
        { timeout: STICKER_DELIVERY_TIMEOUT_MS }
      );
    });

    it('#saveFromMessage posts sticker metadata to the conversation message endpoint', () => {
      StickersAPI.saveFromMessage({
        conversationId: 7,
        messageId: 55,
        title: 'Oi',
        category: 'Saudacoes',
        packName: 'Pack A',
        packPublisher: 'PSR',
      });

      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/conversations/7/messages/55/save_sticker',
        {
          sticker: {
            title: 'Oi',
            category: 'Saudacoes',
            pack_name: 'Pack A',
            pack_publisher: 'PSR',
          },
        },
        { timeout: STICKER_DELIVERY_TIMEOUT_MS }
      );
    });
  });
});
