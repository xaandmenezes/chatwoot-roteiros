class Psr::OutboundEmailPolicy
  ALLOWED_MAILER_NAMES = %w[
    Devise::Mailer
    Enterprise::DeviceVerificationMailer
    EmailDeliveryTestMailer
  ].freeze

  class << self
    def user_emails_only?
      ActiveModel::Type::Boolean.new.cast(ENV.fetch('PSR_USER_EMAILS_ONLY', 'true'))
    end

    def allow_non_user_emails?
      !user_emails_only?
    end

    def allowed_mailer?(mailer_class)
      return true if allow_non_user_emails?
      return false unless mailer_class.is_a?(Class)

      ALLOWED_MAILER_NAMES.any? do |name|
        klass = name.safe_constantize
        klass.is_a?(Class) && mailer_class <= klass
      end
    end
  end
end
