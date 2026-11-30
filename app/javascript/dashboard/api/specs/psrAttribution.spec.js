import psrAttributionAPI from '../psrAttribution';
import ApiClient from '../ApiClient';

describe('#PsrAttributionAPI', () => {
  it('creates correct ApiClient instance', () => {
    expect(psrAttributionAPI).toBeInstanceOf(ApiClient);
    expect(psrAttributionAPI).toHaveProperty('get');
  });

  describe('API calls', () => {
    const originalAxios = window.axios;
    const axiosMock = {
      get: vi.fn(() => Promise.resolve({ data: {} })),
    };

    beforeEach(() => {
      window.axios = axiosMock;
      axiosMock.get.mockClear();
    });

    afterEach(() => {
      window.axios = originalAxios;
    });

    it('requests psr_attribution for the given conversationId', () => {
      psrAttributionAPI.get(42);

      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/conversations/42/psr_attribution',
        undefined
      );
    });

    it('forwards AbortSignal when provided', () => {
      const controller = new AbortController();
      psrAttributionAPI.get(42, { signal: controller.signal });

      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/conversations/42/psr_attribution',
        { signal: controller.signal }
      );
    });
  });
});
