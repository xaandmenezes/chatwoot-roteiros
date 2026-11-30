require 'rails_helper'

RSpec.describe V2::Reports::Attribution::RowsAggregator do
  def build_aggregator(options = {})
    described_class.new(
      counts: { rows: options[:rows], details: options[:details] || {} },
      sort_by: options[:sort_by] || 'conversations_count',
      sort_order: options[:sort_order] || 'desc',
      page: options[:page] || 1,
      per_page: options[:per_page] || 25
    )
  end

  # A grouped-count key is [channel, source, medium, campaign, content, status].
  def row_key(overrides = {})
    {
      channel: 'meta_ads', source: 'facebook', medium: 'cpc', campaign: 'Black Friday', content: 'video', status: 'open'
    }.merge(overrides).values
  end

  describe '#paginated_rows' do
    it 'sums statuses of the same dimension key into one row' do
      rows = {
        row_key(status: 'open') => 3,
        row_key(status: 0) => 1,
        row_key(status: 'resolved') => 4,
        row_key(status: 'pending') => 2,
        row_key(status: 'snoozed') => 1
      }

      row = build_aggregator(rows: rows).paginated_rows.first

      expect(row).to include(
        channel: 'meta_ads', source: 'facebook', medium: 'cpc', campaign: 'Black Friday', content: 'video',
        conversations_count: 11, open_count: 4, resolved_count: 4, pending_count: 2
      )
    end

    it 'keeps conversations of different origins on different rows' do
      rows = {
        row_key(channel: 'meta_ads', source: 'facebook', campaign: 'Black Friday') => 2,
        row_key(channel: 'tracked_link', source: 'google', campaign: 'Search Brand') => 5
      }

      result = build_aggregator(rows: rows).paginated_rows

      expect(result.size).to eq(2)
      expect(result.map { |row| [row[:channel], row[:campaign]] }).to contain_exactly(
        ['meta_ads', 'Black Friday'], ['tracked_link', 'Search Brand']
      )
    end

    it 'collapses any origin outside the attributed channels into untracked' do
      rows = {
        row_key(channel: nil, source: nil, medium: nil, campaign: nil, content: nil) => 2,
        row_key(channel: 'whatsapp', source: nil, medium: nil, campaign: nil, content: nil) => 3
      }

      result = build_aggregator(rows: rows).paginated_rows

      expect(result.size).to eq(1)
      expect(result.first).to include(channel: 'untracked', conversations_count: 5)
    end

    it 'does not explode on nil or blank dimension values' do
      rows = {
        row_key(source: nil, medium: '', campaign: '  ', content: '') => 1,
        row_key(source: nil, medium: '', campaign: '  ', content: 'post-1') => 2
      }

      result = build_aggregator(rows: rows).paginated_rows

      expect(result.map { |row| row[:conversations_count] }).to contain_exactly(1, 2)
      expect(result.map { |row| [row[:source], row[:medium], row[:campaign]] }).to all(eq([nil, nil, nil]))
    end

    it 'paginates the sorted rows' do
      rows = { row_key(campaign: 'A') => 1, row_key(campaign: 'B') => 5, row_key(campaign: 'C') => 3 }

      aggregator = build_aggregator(rows: rows, per_page: 1, page: 2)

      expect(aggregator.paginated_rows.map { |row| row[:campaign] }).to eq(['C'])
      expect(aggregator.meta).to eq(total_rows: 3, page: 2, per_page: 1)
    end

    it 'sorts by a string column honoring the requested direction' do
      rows = { row_key(campaign: 'beta') => 1, row_key(campaign: 'Alpha') => 1 }

      ascending = build_aggregator(rows: rows, sort_by: 'campaign', sort_order: 'asc')

      expect(ascending.paginated_rows.map { |row| row[:campaign] }).to eq(%w[Alpha beta])
    end
  end

  describe 'details' do
    it 'keeps only the five most frequent values per row' do
      rows = { row_key => 6 }
      details = {
        ref_code: {
          row_key + ['ref-a'] => 5, row_key + ['ref-b'] => 4, row_key + ['ref-c'] => 3,
          row_key + ['ref-d'] => 2, row_key + ['ref-e'] => 1, row_key + ['ref-f'] => 1
        },
        ad_id: { row_key + ['ad-1'] => 6 }
      }

      row = build_aggregator(rows: rows, details: details).paginated_rows.first

      expect(row[:ref_codes]).to eq(%w[ref-a ref-b ref-c ref-d ref-e])
      expect(row[:ref_codes_count]).to eq(6)
      expect(row[:ad_ids]).to eq(['ad-1'])
      expect(row[:ad_ids_count]).to eq(1)
    end

    it 'ignores blank detail values and leaves other rows untouched' do
      rows = { row_key => 1, row_key(campaign: 'Other') => 1 }
      details = { ref_code: { row_key + [nil] => 3, row_key(campaign: 'Other') + ['ref-x'] => 1 } }

      result = build_aggregator(rows: rows, details: details).paginated_rows

      first = result.find { |row| row[:campaign] == 'Black Friday' }
      other = result.find { |row| row[:campaign] == 'Other' }
      expect(first).to include(ref_codes: [], ref_codes_count: 0)
      expect(other).to include(ref_codes: ['ref-x'], ref_codes_count: 1)
    end

    it 'reports the full frequency total even when the values are truncated' do
      rows = { row_key => 7 }
      details = { ref_code: { row_key + ['ref-a'] => 7 } }

      row = build_aggregator(rows: rows, details: details).paginated_rows.first

      expect(row[:ref_codes]).to eq(['ref-a'])
      expect(row[:ref_codes_count]).to eq(1)
    end
  end

  describe '#to_csv' do
    it 'renders a header plus one line per row' do
      rows = { row_key => 2 }
      content = build_aggregator(rows: rows).to_csv

      expect(content.lines.first).to include('Channel', 'Campaign', 'Ref Codes (top 5)', 'Ad IDs (top 5)')
      expect(content.lines.size).to eq(2)
      expect(content).to include('Black Friday')
    end
  end
end
