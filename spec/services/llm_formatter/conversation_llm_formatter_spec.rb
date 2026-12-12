require 'rails_helper'

RSpec.describe LlmFormatter::ConversationLlmFormatter do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }
  let(:formatter) { described_class.new(conversation) }

  describe '#format' do
    context 'when conversation has no messages' do
      it 'returns basic conversation info with no messages' do
        expected_output = [
          "Conversation ID: ##{conversation.display_id}",
          "Channel: #{conversation.inbox.channel.name}",
          "Created At: #{conversation.created_at}",
          'Message History:',
          'No messages in this conversation'
        ].join("\n")

        expect(formatter.format).to eq(expected_output)
      end
    end

    context 'when conversation has messages' do
      it 'formats messages in chronological order with sender labels' do
        create(
          :message,
          conversation: conversation,
          message_type: 'incoming',
          content: 'Hello, I need help'
        )

        create(
          :message,
          :bot_message,
          conversation: conversation,
          message_type: 'outgoing',
          content: 'Thanks for reaching out, an agent will reach out to you soon'
        )

        create(
          :message,
          conversation: conversation,
          message_type: 'outgoing',
          content: 'How can I assist you today?'
        )

        expected_output = [
          "Conversation ID: ##{conversation.display_id}",
          "Channel: #{conversation.inbox.channel.name}",
          "Created At: #{conversation.created_at}",
          'Message History:',
          'User: Hello, I need help',
          'Bot: Thanks for reaching out, an agent will reach out to you soon',
          'Support Agent: How can I assist you today?',
          ''
        ].join("\n")

        expect(formatter.format).to eq(expected_output)
      end

      it 'skips deleted messages in full and limited modes' do
        create(:message, conversation: conversation, message_type: 'incoming', content: 'Visible message', created_at: 2.minutes.ago)
        create(
          :message,
          conversation: conversation,
          message_type: 'incoming',
          content: 'This message was deleted',
          content_attributes: { deleted: true },
          created_at: 1.minute.ago
        )

        full_output = formatter.format
        limited_output = formatter.format(token_limit: 10_000)

        expect(full_output).to include('User: Visible message')
        expect(full_output).not_to include('This message was deleted')
        expect(limited_output).to include('User: Visible message')
        expect(limited_output).not_to include('This message was deleted')
      end

      it 'limits messages chronologically when max_messages is provided' do
        5.times do |index|
          create(
            :message,
            conversation: conversation,
            message_type: 'incoming',
            content: "Message #{index + 1}",
            created_at: (5 - index).minutes.ago
          )
        end

        output = formatter.format(max_messages: 2)

        expect(output).not_to include('User: Message 1')
        expect(output).not_to include('User: Message 3')
        expect(output).to include("User: Message 4\nUser: Message 5\n")
      end

      it 'does not let private notes consume the max_messages limit when excluded' do
        create(:message, conversation: conversation, message_type: 'incoming', content: 'Customer question', created_at: 5.minutes.ago)
        3.times do |index|
          create(
            :message,
            conversation: conversation,
            message_type: 'outgoing',
            private: true,
            content: "Internal note #{index + 1}",
            created_at: (3 - index).minutes.ago
          )
        end

        output = formatter.format(max_messages: 2)

        expect(output).to include('User: Customer question')
        expect(output).not_to include('Internal note')
      end

      it 'applies DEFAULT_LIMITED_MESSAGES when token_limit is provided without max_messages' do
        stub_const("#{described_class}::DEFAULT_LIMITED_MESSAGES", 2)
        3.times do |index|
          create(
            :message,
            conversation: conversation,
            message_type: 'incoming',
            content: "Msg #{index + 1}",
            created_at: (3 - index).minutes.ago
          )
        end

        output = formatter.format(token_limit: 10_000)

        expect(output).not_to include('User: Msg 1')
        expect(output).to include("User: Msg 2\nUser: Msg 3\n")
      end
    end

    context 'when include_contact_details is true' do
      it 'includes contact details' do
        expected_output = [
          "Conversation ID: ##{conversation.display_id}",
          "Channel: #{conversation.inbox.channel.name}",
          "Created At: #{conversation.created_at}",
          'Message History:',
          'No messages in this conversation',
          "Contact Details: #{conversation.contact.to_llm_text}"
        ].join("\n")

        expect(formatter.format(include_contact_details: true)).to eq(expected_output)
      end
    end

    context 'when conversation has custom attributes' do
      it 'includes formatted custom attributes in the output' do
        create(
          :custom_attribute_definition,
          account: account,
          attribute_display_name: 'Order ID',
          attribute_key: 'order_id',
          attribute_model: :conversation_attribute
        )

        conversation.update(custom_attributes: { 'order_id' => '12345' })

        expected_output = [
          "Conversation ID: ##{conversation.display_id}",
          "Channel: #{conversation.inbox.channel.name}",
          "Created At: #{conversation.created_at}",
          'Message History:',
          'No messages in this conversation',
          'Conversation Attributes:',
          'Order ID: 12345'
        ].join("\n")

        expect(formatter.format).to eq(expected_output)
      end
    end
  end
end
