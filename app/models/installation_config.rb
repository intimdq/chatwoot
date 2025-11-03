# == Schema Information
#
# Table name: installation_configs
#
#  id               :bigint           not null, primary key
#  locked           :boolean          default(TRUE), not null
#  name             :string           not null
#  serialized_value :jsonb            not null
# == Schema Information
#
# Table name: installation_configs
#
#  id               :bigint           not null, primary key
#  locked           :boolean          default(TRUE), not null
#  name             :string           not null
#  serialized_value :jsonb            not null
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#
# Indexes
#
#  index_installation_configs_on_name                 (name) UNIQUE
#  index_installation_configs_on_name_and_created_at  (name,created_at) UNIQUE
#
class InstallationConfig < ApplicationRecord
  # Some older rows previously used YAML-serialized strings inside this column.
  # We removed the automatic `serialize` YAML coder to avoid ActiveRecord/YAML
  # deserialization issues when the DB column is jsonb and contains native JSON
  # objects. Parsing/normalization is handled defensively in `#value`.

  before_validation :set_lock
  validates :name, presence: true

  default_scope { order(created_at: :desc) }
  scope :editable, -> { where(locked: false) }

  after_commit :clear_cache

  def value
    begin
      # Log a short preview to help diagnose legacy shapes without raising.
      begin
        if defined?(Rails) && Rails.respond_to?(:logger)
          preview = if serialized_value.respond_to?(:to_s)
                      serialized_value.to_s[0, 200]
                    else
                      serialized_value.inspect
                    end
          Rails.logger.info("[INSTALLATION_CONFIG] id=#{id} name=#{name} serialized_value_class=#{serialized_value.class} preview=#{preview}")
        end
      rescue StandardError
        # ignore logging failures
      end

      return {}.with_indifferent_access if new_record? && @attributes['serialized_value']&.value_before_type_cast == '{}'

      sv = serialized_value

      # If someone stored YAML as a string (legacy), try to parse it.
      if sv.is_a?(String)
        begin
          parsed = YAML.safe_load(sv)
          sv = parsed if parsed.is_a?(Hash) || parsed.is_a?(Array)
        rescue StandardError
          # keep sv as string if parsing fails
        end
      end

      # Convert objects that support indifferent access for consistency.
      sv = sv.with_indifferent_access if sv.respond_to?(:with_indifferent_access)

      # If this is the wrapped form { value: ... }, return the inner value.
      if sv.is_a?(Hash)
        return sv.key?(:value) || sv.key?('value') ? sv[:value] : sv
      end

      sv
    rescue StandardError => e
      # As a last resort don't raise to the request path: return a safe fallback.
      if defined?(Rails) && Rails.respond_to?(:logger)
        Rails.logger.error("[INSTALLATION_CONFIG] defensive fallback for id=#{id} name=#{name}: #{e.class}: #{e.message}")
      end
      begin
        return serialized_value['value'] if serialized_value.is_a?(Hash) && serialized_value.key?('value')
      rescue StandardError
        # ignore
      end
      serialized_value.to_s
    end
  end

  def value=(value_to_assigned)
    self.serialized_value = { value: value_to_assigned }.with_indifferent_access
  end

  private

  def set_lock
    begin
      sv = serialized_value
      if sv.is_a?(String)
        begin
          parsed = YAML.safe_load(sv)
          sv = parsed if parsed.is_a?(Hash)
        rescue StandardError
          # ignore
        end
      end

      sv = sv.with_indifferent_access if sv.respond_to?(:with_indifferent_access)
      sv.is_a?(Hash) ? sv[:value] : sv
    rescue StandardError => e
      if defined?(Rails) && Rails.respond_to?(:logger)
        Rails.logger.error("InstallationConfig#set_lock parse error for id=#{id} name=#{name}: #{e.class}: #{e.message}")
      end
      begin
        return serialized_value['value'] if serialized_value.is_a?(Hash) && serialized_value.key?('value')
      rescue StandardError
        # ignore
      end
      serialized_value.to_s
    end
  end
end
