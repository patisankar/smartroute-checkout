Rails.application.routes.draw do
  get "/health", to: proc { [200, { "Content-Type" => "application/json" }, ['{"status":"ok"}']] }

  namespace :api do
    namespace :v1 do
      post "/checkout", to: "checkout#create"
      post "/graphql", to: "graphql#execute"
      get "/payment_attempts", to: "payment_attempts#index"
      get "/payment_attempts/:id", to: "payment_attempts#show"
    end
  end
end
