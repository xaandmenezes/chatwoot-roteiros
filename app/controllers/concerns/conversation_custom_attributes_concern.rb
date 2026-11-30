module ConversationCustomAttributesConcern
  def custom_attributes
    attributes = params.permit(custom_attributes: {})[:custom_attributes]
    @conversation.with_lock do
      # When `merge` is truthy, only the keys sent are updated and the rest are kept, matching the contacts endpoint.
      # Replace stays the default so existing integrations are unaffected.
      resolved = ActiveModel::Type::Boolean.new.cast(params[:merge]) ? @conversation.custom_attributes.merge(attributes || {}) : attributes
      @conversation.custom_attributes = resolved
      @conversation.save!
    end
  end

  def destroy_custom_attributes
    @conversation.with_lock do
      @conversation.custom_attributes = @conversation.custom_attributes.excluding(params[:custom_attributes])
      @conversation.save!
    end
  end
end
