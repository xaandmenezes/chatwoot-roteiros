require 'rails_helper'

RSpec.describe Psr::TouchHistoryRecorder do
  let(:conversation) { create(:conversation) }
  let(:contact) { conversation.contact }
  # Anchored to the current year so the year-in-note rule never depends on when the suite runs.
  let(:occurred_at) { Time.zone.parse("#{Time.current.year}-11-01 10:30") }
  let(:marker) { Digest::SHA256.hexdigest("#{contact.id}:tracked_link:ABC").first(8) }

  def record(identity = 'ABC', time: occurred_at)
    described_class.call(contact: contact, conversation: conversation, channel: 'tracked_link', identity: identity,
                         label: 'Google / cpc', occurred_at: time)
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

  it 'includes the year when the touch is not from the current year' do
    previous_year = Time.current.year - 1
    record(time: Time.zone.parse("#{previous_year}-03-04 09:05"))
    expect(contact.notes.last.content).to include("04/03/#{previous_year} 09:05")
  end

  it 'keeps the short format for a touch from the current year' do
    record
    expect(contact.notes.last.content).not_to include("/#{Time.current.year}")
  end

  it 'accepts an ISO-8601 string as the touch time' do
    previous_year = Time.current.year - 1
    record(time: "#{previous_year}-03-04T09:05:00Z")
    expect(contact.notes.last.content).to include("04/03/#{previous_year} 09:05")
  end

  it 'falls back to the conversation creation time when the touch time is missing or invalid' do
    conversation.update!(created_at: Time.zone.parse('2024-07-08 12:00'))
    record(time: nil)
    record('DEF', time: 'not-a-date')

    expect(contact.notes.last(2).map(&:content)).to all(include('08/07/2024 12:00'))
  end

  it 'deduplicates the same identity but records a different touch' do
    record
    record
    record('DEF')
    expect(contact.notes.count).to eq(2)
  end

  it 'logs note creation errors without raising' do
    allow(contact).to receive(:with_lock).and_yield
    allow(contact.notes).to receive(:create!).and_raise(StandardError, 'failed')
    allow(Rails.logger).to receive(:warn)
    expect { record }.not_to raise_error
    expect(Rails.logger).to have_received(:warn).with(/touch history.*failed/)
  end
end
