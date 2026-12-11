class Captain::SummaryService < Captain::BaseTaskService
  pattr_initialize [:account!, :conversation_display_id!]

  def perform
    make_api_call(
      feature: 'editor',
      messages: [
        { role: 'system', content: system_prompt },
        { role: 'user', content: conversation.to_llm_text(include_contact_details: false) }
      ]
    )
  end

  private

  def system_prompt
    return psr_system_prompt if psr_composer_provider_configured?

    <<~PROMPT
      #{prompt_from_file('summary')}

      Reply in #{account.locale_english_name}.
    PROMPT
  end

  def psr_system_prompt
    Liquid::Template.parse(psr_prompt_from_file('summary')).render('language' => account.locale_english_name)
  end

  def event_name
    'summarize'
  end

  def use_account_openai_hook?
    true
  end
end
