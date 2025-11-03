class GlobalConfig
  VERSION = 'V1'.freeze
  KEY_PREFIX = 'GLOBAL_CONFIG'.freeze
  DEFAULT_EXPIRY = 1.day

  class << self
    def get(*args)
      config_keys = *args
      config = {}

      config_keys.each do |config_key|
        config[config_key] = load_from_cache(config_key)
      end

      typecast_config(config)
      config.with_indifferent_access
    end

    def get_value(arg)
      load_from_cache(arg)
    end

    def clear_cache
      cached_keys = $alfred.with { |conn| conn.keys("#{VERSION}:#{KEY_PREFIX}:*") }
      (cached_keys || []).each do |cached_key|
        $alfred.with { |conn| conn.expire(cached_key, 0) }
      end
    end

    private

    def typecast_config(config)
      general_configs = ConfigLoader.new.general_configs
      config.each do |config_key, config_value|
        config_type = general_configs.find { |c| c['name'] == config_key }&.dig('type')
        config[config_key] = ActiveRecord::Type::Boolean.new.cast(config_value) if config_type == 'boolean'
      end
    end

    def load_from_cache(config_key)
      cache_key = "#{VERSION}:#{KEY_PREFIX}:#{config_key}"
      cached_value = $alfred.with { |conn| conn.get(cache_key) }

      if cached_value.blank?
        value_from_db = db_fallback(config_key)
        cached_value = { value: value_from_db }.to_json
        $alfred.with { |conn| conn.set(cache_key, cached_value, { ex: DEFAULT_EXPIRY }) }
      end

      JSON.parse(cached_value)['value']
    end

    def db_fallback(config_key)
      # Read the DB value directly via SQL to avoid triggering ActiveRecord attribute
      # deserializers (some rows are legacy YAML strings and mixed shapes cause
      # psych/ActiveRecord to raise during model load). This returns a safe value or
      # nil.
      conn = ActiveRecord::Base.connection
      sanitized_key = conn.quote(config_key)
      sql = "SELECT serialized_value::text AS sv_text FROM installation_configs WHERE name = #{sanitized_key} LIMIT 1"
      begin
        row = conn.exec_query(sql).first
        return nil unless row && row['sv_text']
        sv_text = row['sv_text']

        # sv_text can be a JSON string (e.g. '{"value": "Chat Z"}') or a YAML
        # string (starting with '---'). Try JSON.parse first, then YAML.safe_load,
        # and finally fall back to the raw string.
        begin
          parsed = JSON.parse(sv_text) rescue nil
        rescue StandardError
          parsed = nil
        end

        if parsed.nil? && sv_text.strip.start_with?('---')
          begin
            parsed = YAML.safe_load(sv_text)
          rescue StandardError
            parsed = nil
          end

          # Handle legacy Psych dump with !ruby/hash:ActiveSupport::HashWithIndifferentAccess
          # Some legacy rows were serialized with a Ruby-specific tag and YAML safe_load
          # will fail to deserialize them. As a pragmatic fallback, try to extract a
          # simple `value: ...` scalar from the raw YAML text so we don't return the
          # raw YAML document into the client JS.
          if parsed.nil? && sv_text.include?('ActiveSupport::HashWithIndifferentAccess')
            if (m = sv_text.match(/value:\s*(.+)\s*$/m))
              parsed = { 'value' => m[1].strip }
            end
          end
        end

        if parsed.is_a?(Hash)
          return parsed['value'] || parsed[:value]
        elsif !parsed.nil?
          return parsed
        else
          # sv_text might be a plain JSON scalar like '"Chat Z"' or a plain string
          begin
            maybe_json = JSON.parse(sv_text) rescue nil
            return maybe_json unless maybe_json.nil?
          rescue StandardError
            # ignore
          end
          return sv_text.to_s
        end
      rescue StandardError => e
        Rails.logger.error("GlobalConfig.db_fallback SQL read error for key=#{config_key}: #{e.class}: #{e.message}") if defined?(Rails) && Rails.respond_to?(:logger)
        nil
      end
    end
  end
end
