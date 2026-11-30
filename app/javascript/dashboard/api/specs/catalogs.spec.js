import CatalogsAPI, {
  CATALOG_DELIVERY_TIMEOUT_MS,
  CATALOG_REQUEST_TIMEOUT_MS,
  CATALOG_UPLOAD_TIMEOUT_MS,
} from '../catalogs';
import ApiClient from '../ApiClient';

describe('#CatalogsAPI', () => {
  it('creates correct instance', () => {
    expect(CatalogsAPI).toBeInstanceOf(ApiClient);
    expect(CatalogsAPI).toHaveProperty('get');
    expect(CatalogsAPI).toHaveProperty('show');
    expect(CatalogsAPI).toHaveProperty('create');
    expect(CatalogsAPI).toHaveProperty('update');
    expect(CatalogsAPI).toHaveProperty('archive');
    expect(CatalogsAPI).toHaveProperty('unarchive');
    expect(CatalogsAPI).toHaveProperty('deliver');
  });

  it('uses the catalogs resource under the account scope', () => {
    expect(CatalogsAPI.resource).toBe('catalogs');
    expect(CatalogsAPI.options.accountScoped).toBe(true);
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
      CatalogsAPI.get({ status: 'active' });
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/accounts/42/catalogs',
        {
          params: { status: 'active' },
          timeout: CATALOG_REQUEST_TIMEOUT_MS,
        }
      );

      CatalogsAPI.show(3);
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/accounts/42/catalogs/3',
        { timeout: CATALOG_REQUEST_TIMEOUT_MS }
      );
    });

    it('#create and #update pass upload progress and upload timeout', () => {
      const formData = new FormData();
      const onUploadProgress = vi.fn();

      CatalogsAPI.create(formData, onUploadProgress);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/catalogs',
        formData,
        { onUploadProgress, timeout: CATALOG_UPLOAD_TIMEOUT_MS }
      );

      CatalogsAPI.update(3, formData, onUploadProgress);
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/catalogs/3',
        formData,
        { onUploadProgress, timeout: CATALOG_UPLOAD_TIMEOUT_MS }
      );
    });

    it('#archive and #unarchive pass the request timeout', () => {
      CatalogsAPI.archive(3);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/catalogs/3/archive',
        null,
        { timeout: CATALOG_REQUEST_TIMEOUT_MS }
      );

      CatalogsAPI.unarchive(3);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/catalogs/3/unarchive',
        null,
        { timeout: CATALOG_REQUEST_TIMEOUT_MS }
      );
    });

    it('#deliver posts the attempt fields to the conversation endpoint with timeout', () => {
      CatalogsAPI.deliver({
        conversationId: 7,
        catalogId: 3,
        attemptKey: 'attempt-1',
        fileVersion: 'blob-1',
      });

      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/conversations/7/catalog_deliveries',
        {
          catalog_delivery: {
            catalog_id: 3,
            attempt_key: 'attempt-1',
            file_version: 'blob-1',
          },
        },
        { timeout: CATALOG_DELIVERY_TIMEOUT_MS }
      );
    });
  });
});
