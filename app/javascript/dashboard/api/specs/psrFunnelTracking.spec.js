import psrFunnelTrackingAPI from '../psrFunnelTracking';
import ApiClient from '../ApiClient';

describe('#PsrFunnelTrackingAPI', () => {
  it('creates an account-scoped ApiClient instance for psr', () => {
    expect(psrFunnelTrackingAPI).toBeInstanceOf(ApiClient);
    expect(psrFunnelTrackingAPI.resource).toBe('psr');
    expect(psrFunnelTrackingAPI.options.accountScoped).toBe(true);
  });

  describe('API calls', () => {
    const originalAxios = window.axios;
    const originalPath = window.location.pathname;
    const axiosMock = {
      get: vi.fn(() => Promise.resolve({ data: {} })),
      post: vi.fn(() => Promise.resolve({ data: {} })),
      patch: vi.fn(() => Promise.resolve({ data: {} })),
      delete: vi.fn(() => Promise.resolve({ data: {} })),
    };

    beforeEach(() => {
      window.axios = axiosMock;
      window.history.pushState(
        {},
        '',
        '/app/accounts/42/settings/funnel-tracking'
      );
      vi.clearAllMocks();
    });

    afterEach(() => {
      window.axios = originalAxios;
      window.history.pushState({}, '', originalPath);
    });

    it('requests funnel stages', () => {
      psrFunnelTrackingAPI.getStages();

      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/funnel_stages'
      );
    });

    it('creates, updates, deletes, and reorders funnel stages', () => {
      const payload = {
        name: 'Em orçamento',
        role: 'open_quote',
        color: '#F59E0B',
        label_titles: ['orcamento'],
        active: true,
      };

      psrFunnelTrackingAPI.createStage(payload);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/funnel_stages',
        { funnel_stage: payload }
      );

      psrFunnelTrackingAPI.updateStage(7, { name: 'Orçamento enviado' });
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/funnel_stages/7',
        { funnel_stage: { name: 'Orçamento enviado' } }
      );

      psrFunnelTrackingAPI.deleteStage(7);
      expect(axiosMock.delete).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/funnel_stages/7'
      );

      psrFunnelTrackingAPI.reorderStages([3, 1, 2]);
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/funnel_stages/reorder',
        { ordered_ids: [3, 1, 2] }
      );
    });

    it('requests label mappings with optional mapping_type filter', () => {
      psrFunnelTrackingAPI.getMappings();
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/label_mappings',
        undefined
      );

      psrFunnelTrackingAPI.getMappings('origin');
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/label_mappings',
        { params: { mapping_type: 'origin' } }
      );
    });

    it('creates, updates, and deletes label mappings', () => {
      const payload = {
        label_title: 'origem-ig',
        mapping_type: 'origin',
        canonical_value: 'Instagram Bio',
        origin_channel: 'instagram',
        utm_source: 'instagram',
        utm_medium: 'bio',
        priority: 10,
        active: true,
      };

      psrFunnelTrackingAPI.createMapping(payload);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/label_mappings',
        { label_mapping: payload }
      );

      psrFunnelTrackingAPI.updateMapping(11, { canonical_value: 'Meta Ads' });
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/label_mappings/11',
        { label_mapping: { canonical_value: 'Meta Ads' } }
      );

      psrFunnelTrackingAPI.deleteMapping(11);
      expect(axiosMock.delete).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/label_mappings/11'
      );
    });
  });
});
