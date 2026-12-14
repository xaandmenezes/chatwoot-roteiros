require 'rails_helper'

RSpec.describe Psr::Recap::GeneratorService do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) do
    create(
      :contact,
      account: account,
      name: '+55 73 99999-8888',
      phone_number: '+5573999998888',
      email: 'cliente.secreto@example.com',
      custom_attributes: {
        'data_de_chegada' => '2026-12-24T12:00:00.000Z',
        'fim_da_viagem' => '2026-12-31T12:00:00.000Z'
      }
    )
  end
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:stage) { Psr::FunnelStage.create!(account: account, name: 'Orçamento', slug: 'orcamento', role: 'open_quote', position: 1) }
  let(:conversation) do
    create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      psr_funnel_stage: stage,
      custom_attributes: { 'temperatura_lead' => 'quente' }
    )
  end
  let(:ai_client) { instance_double(Psr::Ai::Client, configured?: true) }

  describe '#call' do
    it 'generates a full recap without leaking contact phone or email to the LLM prompt' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Queremos passeio privativo para Trancoso em casal.')
      last_msg = create(:message, account: account, inbox: inbox, conversation: conversation, sender: agent,
                                  message_type: :outgoing, content: 'Orçamento enviado para 26/12, aguardando confirmação.')

      captured_prompt = nil
      allow(ai_client).to receive(:chat) do |args|
        captured_prompt = args
        {
          content: "```json\n{\"changed\":true,\"summary\":\"Casal busca passeio privativo para Trancoso (24/12 a 31/12).\"}\n```",
          provider_id: 'prov-1',
          model: 'gpt-4.1-mini',
          usage: { input_tokens: 120, output_tokens: 45 }
        }
      end

      result = described_class.new(conversation: conversation, mode: :full, client: ai_client).call

      expect(captured_prompt[:system]).to include('NUNCA inclua números de telefone')
      expect(captured_prompt[:messages].first[:content]).to include('Orçamento', 'quente', '2026-12-24', '2026-12-31')
      expect(captured_prompt[:messages].first[:content]).not_to include('99999-8888', '5573999998888', 'cliente.secreto@example.com')
      expect(result).to include(
        changed: true,
        summary: 'Casal busca passeio privativo para Trancoso (24/12 a 31/12).',
        latest_message_id: last_msg.id,
        mode: :full,
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini'
      )
    end

    it 'passes only messages after last_message_id and the previous summary in incremental mode' do
      old_msg = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                                 message_type: :incoming, content: 'Mensagem antiga que já foi resumida.')
      new_msg = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                                 message_type: :incoming, content: 'Fechamos Trancoso e incluímos Caraíva no roteiro.')
      recap = Psr::ConversationRecap.create!(
        conversation: conversation,
        summary_text: 'Casal interessado em Trancoso.',
        last_message_id: old_msg.id
      )

      captured_user_prompt = nil
      allow(ai_client).to receive(:chat) do |args|
        captured_user_prompt = args[:messages].first[:content]
        {
          content: { 'changed' => true, 'summary' => 'Casal fechou Trancoso e incluiu Caraíva no roteiro.' },
          provider_id: 'prov-1',
          model: 'gpt-4.1-mini',
          usage: {}
        }
      end

      result = described_class.new(conversation: conversation, recap: recap, mode: :incremental, client: ai_client).call

      expect(captured_user_prompt).to include('Recap anterior:', 'Casal interessado em Trancoso.', 'Caraíva')
      expect(captured_user_prompt).not_to include('Mensagem antiga que já foi resumida.')
      expect(result[:changed]).to be(true)
      expect(result[:mode]).to eq(:incremental)
      expect(result[:latest_message_id]).to eq(new_msg.id)
    end

    it 'excludes retroactively imported historical messages from incremental delta and preserves chronological latest_message_id' do
      old_live = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                                  message_type: :incoming, content: 'Mensagem ao vivo já resumida.', created_at: 2.hours.ago)
      recap = Psr::ConversationRecap.create!(
        conversation: conversation,
        summary_text: 'Casal interessado em Trancoso.',
        last_message_id: old_live.id
      )
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Histórico retroativo de novembro que não é novidade.',
                       created_at: 10.days.ago, historical_import: true, additional_attributes: { 'ryze_historical_sync' => true })
      new_live = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                                  message_type: :incoming, content: 'Agora queremos fechar Arraial também.', created_at: 1.hour.ago)

      captured_user_prompt = nil
      allow(ai_client).to receive(:chat) do |args|
        captured_user_prompt = args[:messages].first[:content]
        {
          content: { 'changed' => true, 'summary' => 'Casal fechou Trancoso e adicionou Arraial.' },
          provider_id: 'prov-1',
          model: 'gpt-4.1-mini',
          usage: {}
        }
      end

      result = described_class.new(conversation: conversation, recap: recap, mode: :incremental, client: ai_client).call

      expect(captured_user_prompt).to include('Agora queremos fechar Arraial também.')
      expect(captured_user_prompt).not_to include('Histórico retroativo de novembro')
      expect(result[:latest_message_id]).to eq(new_live.id)
    end

    it 'orders historical messages before live messages in full mode and keeps the chronologically latest message id' do
      live_msg = create(:message, account: account, inbox: inbox, conversation: conversation, sender: agent,
                                  message_type: :outgoing, content: 'Resposta recente ao vivo.', created_at: 1.hour.ago)
      historical_msg = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                                        message_type: :incoming, content: 'Primeira mensagem histórica antiga.',
                                        created_at: 5.days.ago, historical_import: true,
                                        additional_attributes: { 'ryze_historical_sync' => true })
      stale_recap = Psr::ConversationRecap.create!(
        conversation: conversation,
        summary_text: 'Recap anterior com cursor invertido.',
        last_message_id: historical_msg.id
      )

      captured_user_prompt = nil
      allow(ai_client).to receive(:chat) do |args|
        captured_user_prompt = args[:messages].first[:content]
        {
          content: { 'changed' => true, 'summary' => 'Resumo cronológico atualizado.' },
          provider_id: 'prov-1',
          model: 'gpt-4.1-mini',
          usage: {}
        }
      end

      result = described_class.new(conversation: conversation, recap: stale_recap, mode: :full, client: ai_client).call

      expect(historical_msg.id).to be > live_msg.id
      expect(captured_user_prompt.index('Primeira mensagem histórica antiga.')).to be < captured_user_prompt.index('Resposta recente ao vivo.')
      expect(result[:latest_message_id]).to eq(live_msg.id)
    end

    it 'truncates overly long summaries safely to 500 characters' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Quero orçamento detalhado de vários passeios.')
      allow(ai_client).to receive(:chat).and_return(
        content: { 'changed' => true, 'summary' => 'A' * 700 },
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        usage: {}
      )

      result = described_class.new(conversation: conversation, mode: :full, client: ai_client).call
      expect(result[:summary].length).to eq(500)
    end

    it 'extracts and normalizes travel dates and interests in the same Recap call' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Ficaremos no Shalimar de 06/01 a 13/01, queremos Coroa Vermelha privativo.')
      allow(ai_client).to receive(:chat).and_return(
        content: {
          'changed' => true,
          'summary' => 'Cliente hospedada no Shalimar de 06/01 a 13/01 busca Coroa Vermelha privativo.',
          'data_de_chegada' => '2027-01-06',
          'fim_da_viagem' => '2027-01-13',
          'dates_confidence' => 'high',
          'dates_evidence' => 'Cliente informou hospedagem de 06/01 a 13/01',
          'interests' => ['Coroa Vermelha', 'Shalimar', 'coroa vermelha']
        },
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        usage: {}
      )

      result = described_class.new(conversation: conversation, mode: :full, client: ai_client).call

      expect(result[:travel_dates]).to eq(
        data_de_chegada: '2027-01-06',
        fim_da_viagem: '2027-01-13',
        confidence: 'high',
        evidence: 'Cliente informou hospedagem de 06/01 a 13/01',
        interests: ['Coroa Vermelha', 'Shalimar']
      )
    end

    it 'downgrades incoherent or missing travel dates to low confidence' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Quero viajar em janeiro.')
      allow(ai_client).to receive(:chat).and_return(
        content: {
          'changed' => true,
          'summary' => 'Cliente busca viagem em janeiro.',
          'data_de_chegada' => '2027-01-20',
          'fim_da_viagem' => '2027-01-10',
          'dates_confidence' => 'high',
          'dates_evidence' => 'Datas invertidas',
          'interests' => []
        },
        provider_id: 'prov-1',
        model: 'gpt-4.1-mini',
        usage: {}
      )

      result = described_class.new(conversation: conversation, mode: :full, client: ai_client).call

      expect(result[:travel_dates]).to include(
        data_de_chegada: nil,
        fim_da_viagem: nil,
        confidence: 'low'
      )
    end

    it 'reads conversations longer than 45 messages completely in full mode so initial dates are preserved' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Do dia 30 ao dia 04, dezembro e janeiro')
      55.times do |idx|
        create(:message, account: account, inbox: inbox, conversation: conversation, sender: agent,
                         message_type: :outgoing, content: "Detalhe #{idx + 1}")
      end

      captured_prompt = nil
      allow(ai_client).to receive(:chat) do |args|
        captured_prompt = args
        {
          content: {
            'changed' => true,
            'summary' => 'Cliente viaja de 30/12 a 04/01.',
            'data_de_chegada' => '2026-12-30',
            'fim_da_viagem' => '2027-01-04',
            'dates_confidence' => 'high',
            'dates_evidence' => 'Cliente informou do dia 30 ao dia 04 (dezembro e janeiro)',
            'interests' => []
          },
          provider_id: 'prov-1',
          model: 'gpt-4.1-mini',
          usage: {}
        }
      end

      result = described_class.new(conversation: conversation, mode: :full, client: ai_client).call

      expect(described_class::FULL_MESSAGE_LIMIT).to eq(300)
      expect(described_class::FULL_MAX_CHARS).to eq(48_000)
      expect(captured_prompt[:system]).to include('mesmo informando só chegada ou só saída')
      expect(captured_prompt[:messages].first[:content]).to include('Do dia 30 ao dia 04, dezembro e janeiro', 'Detalhe 55')
      expect(result[:travel_dates]).to include(data_de_chegada: '2026-12-30', fim_da_viagem: '2027-01-04', confidence: 'high')
    end

    it 'raises NotConfiguredError when no AI provider is configured for recap' do
      unconfigured_client = instance_double(Psr::Ai::Client, configured?: false)

      expect do
        described_class.new(conversation: conversation, client: unconfigured_client).call
      end.to raise_error(Psr::Ai::Client::NotConfiguredError)
    end
  end
end
