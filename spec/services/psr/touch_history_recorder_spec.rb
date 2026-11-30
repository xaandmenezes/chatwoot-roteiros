require 'rails_helper'

RSpec.describe Psr::TouchHistoryRecorder do
  let(:conversation) { create(:conversation) }
  let(:contact) { conversation.contact }
  let(:occurred_at) { Time.zone.parse('2026-11-01 10:30') }
  let(:marker) { Digest::SHA256.hexdigest("#{contact.id}:tracked_link:ABC").first(8) }

  def record(identity = 'ABC')
    described_class.call(contact: contact, conversation: conversation, channel: 'tracked_link', identity: identity,
                         label: 'Google / cpc', occurred_at: occurred_at)
  end

  it 'creates a system note with its marker and time' do
    record
    expect(contact.notes.last).to have_attributes(content: "Origem do contato: Google / cpc · 01/11 10:30 [psr:#{marker}]", user_id: nil)
  end

  it 'uses the account reporting timezone' do
    conversation.account.update!(reporting_timezone: 'America/Sao_Paulo')
    record
    expect(contact.notes.last.content).to include('01/11 07:30')
  end

  it 'deduplicates the same identity but records a different touch' do
    record
    record
    record('DEF')
    expect(contact.notes.count).to eq(2)
  end

  it 'logs note creation errors without raising' do
    allow(contact.notes).to receive(:create!).and_raise(StandardError, 'failed')
    allow(Rails.logger).to receive(:warn)
    expect { record }.not_to raise_error
    expect(Rails.logger).to have_received(:warn).with(/touch history.*failed/)
  end
end
