require 'rails_helper'

RSpec.describe Psr::TextRuleMatcher do
  describe '.match' do
    it 'matches CTWA tour markers case-insensitively with tour and campaign metadata' do
      match = described_class.match('Olá! Gostaria de saber mais sobre Caraíva *lal-car*')

      expect(match).to be_present
      expect(match.rule_type).to eq('text_marker')
      expect(match.source).to eq('meta')
      expect(match.medium).to eq('cpc')
      expect(match.campaign).to eq('lal_views_reels')
      expect(match.content).to eq('lal_car')
      expect(match.passeio).to eq('Caraíva')
    end

    it 'matches state CTWA markers' do
      match = described_class.match('Quero informações *CPRJ*')

      expect(match).to be_present
      expect(match.rule_type).to eq('text_marker')
      expect(match.source).to eq('meta')
      expect(match.content).to eq('cprj')
      expect(match.passeio).to be_nil
    end

    it 'matches organic text phrase rules' do
      direct = described_class.match('Oi, vim do Direct do Instagram para orçamento')
      expect(direct.rule_type).to eq('text_phrase')
      expect(direct.source).to eq('instagram')
      expect(direct.medium).to eq('direct')

      site = described_class.match('Olá, vim pelo Site!')
      expect(site.source).to eq('site')
      expect(site.medium).to eq('website')

      vivo = described_class.match('Vim do @vivonapraia')
      expect(vivo.source).to eq('vivonapraia')
      expect(vivo.medium).to eq('referral')
    end

    it 'respects rule priority when multiple patterns appear in the same message' do
      match = described_class.match('vim pelo Site *CPRJ* *RMK-ROTA*')

      expect(match.pattern).to eq('*RMK-ROTA*')
      expect(match.passeio).to eq('Rota do Descobrimento')
    end

    it 'returns nil for blank or unmatched text' do
      expect(described_class.match(nil)).to be_nil
      expect(described_class.match('')).to be_nil
      expect(described_class.match('Boa tarde, quanto custa o passeio?')).to be_nil
    end
  end
end
