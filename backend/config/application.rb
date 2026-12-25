require_relative "boot"
require "rails/all"

Bundler.require(*Rails.groups)

module SmartCheckout
  class Application < Rails::Application
    config.load_defaults 8.0
    config.api_only = true
    config.active_job.queue_adapter = :sidekiq
    config.middleware.insert_before 0, Rack::Cors do
      allow do
        origins ENV.fetch("FRONTEND_ORIGIN", "http://localhost:5173")
        resource "*", headers: :any, methods: %i[get post options]
      end
    end
  end
end
