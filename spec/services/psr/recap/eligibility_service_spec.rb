require 'rails_helper'

RSpec.describe Psr::Recap::EligibilityService do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) { create(:contact, account: account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, status: :open) }
  let(:settings) do
    instance_double(
      Psr::Ai::Settings,
      feature_configured_fast?: true,
      auto_recap_enabled?: true,
      recap_daily_account_limit: 150
    )
  end

  after do
    Redis::Alfred.delete(Psr::Recap::TriggerService.daily_account_key(account.id))
  end

  def add_message(sender:, type:, content:, **attrs)
    create(
      :message,
      account: account,
      inbox: inbox,
      conversation: conversation,
      sender: sender,
      message_type: type,
      content: content,
      **attrs
    )
  end

  def add_audio_message(sender:, type:, transcript:)
    message = create(
      :message,
      account: account,
      inbox: inbox,
      conversation: conversation,
      sender: sender,
      message_type: type,
      content: nil
    )
    attachment = message.attachments.create!(account: account, file_type: :audio)
    Ryze::AudioTranscription.create!(attachment: attachment, status: :completed, text: transcript)
    message
  end

  def seed_bilateral_depth
    add_message(sender: contact, type: :incoming, content: 'Olá, estamos planejando viajar para Porto Seguro em família.')
    add_message(sender: agent, type: :outgoing, content: 'Perfeito! Quantos adultos e crianças vêm no grupo?')
    add_message(sender: contact, type: :incoming, content: 'Somos 4 adultos e 2 crianças, queremos conhecer Trancoso.')
    add_message(sender: agent, type: :outgoing, content: 'Temos passeio privativo e compartilhado para Trancoso e Caraíva.')
    add_message(sender: contact, type: :incoming, content: 'Prefiro passeio privativo com saída do nosso hotel em Taperapuã.')
    add_message(sender: agent, type: :outgoing, content: 'Vou preparar o orçamento completo para vocês ainda hoje.')
  end

  describe '.substantive_message?' do
    it 'filters micro-fillers, emoji-only, private, deleted, and forwarded messages while keeping audio transcripts' do
      filler = add_message(sender: contact, type: :incoming, content: 'Tá bom!! 😊')
      greeting = add_message(sender: contact, type: :incoming, content: 'Bom dia!')
      private_note = add_message(sender: agent, type: :outgoing, content: 'Cliente pediu desconto especial', private: true)
      forwarded = add_message(
        sender: contact,
        type: :incoming,
        content: 'Mensagem encaminhada longa com detalhes do passeio',
        content_attributes: { forwarded_message_id: 999 }
      )
      audio = add_audio_message(sender: contact, type: :incoming, transcript: 'ok')
      real_text = add_message(sender: contact, type: :incoming, content: 'Quero orçamento para Recife de Fora.')

      expect(described_class.substantive_message?(filler)).to be(false)
      expect(described_class.substantive_message?(greeting)).to be(false)
      expect(described_class.substantive_message?(private_note)).to be(false)
      expect(described_class.substantive_message?(forwarded)).to be(false)
      expect(described_class.substantive_message?(audio)).to be(true)
      expect(described_class.substantive_message?(real_text)).to be(true)
    end
  end

  describe '#evaluate static guardrails' do
    it 'rejects group, unconfigured, disabled, non-open, lost-stage, and inactive conversations' do
      group_contact = create(:contact, account: account, identifier: '120363000000000@g.us')
      group_conv = create(:conversation, account: account, inbox: inbox, contact: group_contact)
      expect(described_class.new(group_conv, settings: settings).evaluate).to eq(eligible: false, reason: :group)

      allow(settings).to receive(:feature_configured_fast?).with('recap').and_return(false)
      expect(described_class.new(conversation, settings: settings).evaluate).to eq(eligible: false, reason: :not_configured)

      allow(settings).to receive(:feature_configured_fast?).with('recap').and_return(true)
      allow(settings).to receive(:auto_recap_enabled?).and_return(false)
      expect(described_class.new(conversation, settings: settings).evaluate).to eq(eligible: false, reason: :disabled)

      allow(settings).to receive(:auto_recap_enabled?).and_return(true)
      conversation.update!(status: :resolved)
      expect(described_class.new(conversation, settings: settings).evaluate).to eq(eligible: false, reason: :not_open)

      lost_stage = Psr::FunnelStage.create!(account: account, name: 'Perdido', slug: 'perdido', role: 'lost', position: 1)
      conversation.update!(status: :open, psr_funnel_stage: lost_stage)
      expect(described_class.new(conversation, settings: settings).evaluate).to eq(eligible: false, reason: :lost_stage)

      conversation.update!(psr_funnel_stage: nil, last_activity_at: 31.days.ago)
      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(eligible: false, reason: :inactive)
    end

    it 'rejects actively updating recaps and recovers stale updating locks after 2 minutes' do
      seed_bilateral_depth
      Psr::ConversationRecap.create!(conversation: conversation, status: 'updating')

      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(
        eligible: false,
        reason: :already_updating
      )

      travel_to(3.minutes.from_now) do
        expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(
          eligible: true,
          mode: :full,
          reason: nil
        )
      end
    end

    it 'rejects past trips unless a substantive incoming message arrived after the trip end date' do
      contact.update!(
        custom_attributes: {
          'data_de_chegada' => (Date.current - 15.days).iso8601,
          'fim_da_viagem' => (Date.current - 10.days).iso8601
        }
      )
      travel_to(12.days.ago) { seed_bilateral_depth }

      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(
        eligible: false,
        reason: :past_trip
      )

      add_message(
        sender: contact,
        type: :incoming,
        content: 'Voltaremos a Porto Seguro mês que vem e queremos novos passeios!'
      )
      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(
        eligible: true,
        mode: :full,
        reason: nil
      )
    end
  end

  describe '#evaluate initial recap rules' do
    it 'requires bilateral dialogue with a human User reply and sufficient depth' do
      6.times { |idx| add_message(sender: contact, type: :incoming, content: "Mensagem substantiva número #{idx + 1} do cliente.") }
      expect(described_class.new(conversation, settings: settings).evaluate).to eq(eligible: false, reason: :not_bilateral)

      add_message(sender: agent, type: :outgoing, content: 'Oi')
      expect(described_class.new(conversation, settings: settings).evaluate).to eq(eligible: true, mode: :full, reason: nil)
    end

    it 'returns below_depth when bilateral messages do not reach message, audio, or char thresholds' do
      add_message(sender: contact, type: :incoming, content: 'Quero saber valores de passeios.')
      add_message(sender: agent, type: :outgoing, content: 'Qual passeio você prefere?')

      expect(described_class.new(conversation, settings: settings).evaluate).to eq(eligible: false, reason: :below_depth)

      add_audio_message(sender: contact, type: :incoming, transcript: 'Quero Trancoso.')
      add_audio_message(sender: agent, type: :outgoing, transcript: 'Temos saída amanhã.')
      expect(described_class.new(conversation, settings: settings).evaluate).to eq(eligible: true, mode: :full, reason: nil)
    end
  end

  describe '#evaluate subsequent incremental and full refresh rules' do
    it 'enforces cooldown, conversation daily cap, account daily cap, delta threshold, and full refresh cycle' do
      first_msg = add_message(sender: contact, type: :incoming, content: 'Primeira mensagem da conversa sobre Trancoso.')
      recap = Psr::ConversationRecap.create!(
        conversation: conversation,
        summary_text: 'Cliente interessado em Trancoso.',
        last_message_id: first_msg.id,
        generated_at: 2.minutes.ago,
        daily_updates_date: Date.current,
        daily_updates_count: 1
      )

      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(eligible: false, reason: :cooldown)

      recap.update!(generated_at: 10.minutes.ago, daily_updates_count: 4)
      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(eligible: false, reason: :conv_daily_cap)

      recap.update!(daily_updates_count: 1)
      allow(settings).to receive(:recap_daily_account_limit).and_return(1)
      Redis::Alfred.set(Psr::Recap::TriggerService.daily_account_key(account.id), '1', ex: 60)
      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(eligible: false, reason: :account_daily_cap)

      allow(settings).to receive(:recap_daily_account_limit).and_return(150)
      add_message(sender: contact, type: :incoming, content: 'ok')
      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(eligible: false, reason: :insufficient_delta)

      add_audio_message(sender: contact, type: :incoming, transcript: 'Fechamos para sexta-feira!')
      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(
        eligible: true,
        mode: :incremental,
        reason: nil
      )

      recap.update!(incremental_updates_count: 8)
      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(
        eligible: true,
        mode: :full,
        reason: nil
      )
    end

    it 'does not count retroactively imported historical messages as new recap delta messages' do
      live_time = 1.hour.ago.change(usec: 0)
      last_live = add_message(
        sender: contact,
        type: :incoming,
        content: 'Fechamos o passeio de Trancoso para sexta-feira.',
        created_at: live_time
      )
      Psr::ConversationRecap.create!(
        conversation: conversation,
        summary_text: 'Cliente confirmou Trancoso para sexta-feira.',
        last_message_id: last_live.id,
        generated_at: 10.minutes.ago
      )

      3.times do |idx|
        add_message(
          sender: contact,
          type: :incoming,
          content: "Mensagem histórica antiga número #{idx + 1} com bastante texto para passar do threshold.",
          created_at: (idx + 2).days.ago,
          historical_import: true,
          additional_attributes: { 'ryze_historical_sync' => true }
        )
      end
      # Same-second tie with last_live must also stay excluded when marked historical_import
      add_message(
        sender: contact,
        type: :incoming,
        content: 'Mensagem histórica no mesmo segundo da última mensagem ao vivo.',
        created_at: live_time,
        historical_import: true,
        additional_attributes: { 'ryze_historical_sync' => true }
      )

      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(
        eligible: false,
        reason: :insufficient_delta
      )

      3.times do |idx|
        add_message(
          sender: contact,
          type: :incoming,
          content: "Nova mensagem ao vivo número #{idx + 1} após o último recap.",
          created_at: live_time + (idx + 1).minutes
        )
      end

      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(
        eligible: true,
        mode: :incremental,
        reason: nil
      )
    end

    it 'scans chronologically newest messages for initial recap even when many historical imports have higher ids' do
      seed_bilateral_depth
      65.times do |idx|
        add_message(
          sender: contact,
          type: :incoming,
          content: "Histórico antigo #{idx + 1} antes da conversa atual.",
          created_at: (idx + 2).days.ago,
          historical_import: true,
          additional_attributes: { 'ryze_historical_sync' => true }
        )
      end

      expect(described_class.new(conversation.reload, settings: settings).evaluate).to eq(
        eligible: true,
        mode: :full,
        reason: nil
      )
    end
  end
end
