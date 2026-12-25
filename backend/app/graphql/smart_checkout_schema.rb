class SmartCheckoutSchema < GraphQL::Schema
  query Types::QueryType
  mutation Types::MutationType

  # Abuse limits: query shape, cost, page size and wall-clock time.
  max_depth 8
  max_complexity 300
  complexity_cost_calculation_mode(:future)
  default_page_size 25
  default_max_page_size 100
  use GraphQL::Schema::Timeout, max_seconds: 5

  # Schema discovery tooling is for development and test only.
  disable_introspection_entry_points if Rails.env.production?
end
