require 'rails_helper'

RSpec.describe Ryze::WebhookEvent do
  def revoke(actor)
    described_class.new(ActionController::Parameters.new(
                          event: 'message.exchange',
                          data: {
                            direction: 'incoming', id: 'original', chat: { jid: 'test@lid' },
                            message: { type: 'message_revoke', revoke: { revokeType: actor } }
                          }
                        ))
  end

  it 'attributes only a sender revocation to the customer' do
    expect(revoke('sender_revoke')).to be_customer_revoked
    expect(revoke('admin_revoke')).not_to be_customer_revoked
    expect(revoke('admin_revoke')).to be_valid
  end

  it 'rejects a revoke with unknown provenance' do
    expect(revoke(nil)).not_to be_valid
    expect(revoke('unexpected')).not_to be_valid
  end

  it 'identifies incoming private messages and extracts adOrigin and ISO8601 timestamp' do
    event = described_class.new(ActionController::Parameters.new(
                                  event: 'message.exchange',
                                  data: {
                                    id: 'msg-1',
                                    direction: 'incoming',
                                    timestamp: '2026-11-29T18:00:00-03:00',
                                    chat: { jid: '5511999999999@s.whatsapp.net', type: 'private' },
                                    message: {
                                      type: 'image',
                                      adOrigin: { ctwaClid: 'ctwa-1', sourceApp: 'instagram' }
                                    }
                                  }
                                ))

    expect(event).to be_incoming_private
    expect(event).not_to be_incoming_private_text
    expect(event.ad_origin).to eq('ctwaClid' => 'ctwa-1', 'sourceApp' => 'instagram')
    expect(event.timestamp_iso).to eq('2026-11-29T21:00:00Z')
  end

  it 'rejects incoming_private? for group or outgoing events and handles invalid timestamp' do
    event = described_class.new(ActionController::Parameters.new(
                                  event: 'message.exchange',
                                  data: {
                                    id: 'msg-2',
                                    direction: 'incoming',
                                    timestamp: 'invalid',
                                    chat: { jid: '120363001@g.us', type: 'group' },
                                    message: { type: 'text' }
                                  }
                                ))

    expect(event).not_to be_incoming_private
    expect(event.ad_origin).to be_nil
    expect(event.timestamp_iso).to be_nil
  end
end
