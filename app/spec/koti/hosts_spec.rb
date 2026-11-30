# frozen_string_literal: true

require 'open3'

RSpec.describe 'KOTI_HOSTS' do
  context 'when RAILS_ENV is production' do
    def hosts(env)
      output, status = Open3.capture2e({ 'RAILS_ENV' => 'production', 'SECRET_KEY_BASE' => 'x' * 64 }.merge(env),
                                       'bin/rails', 'runner', 'print Rails.application.config.hosts.inspect',
                                       chdir: Rails.root.to_s)
      raise output unless status.success?

      output.lines.last
    end

    it 'answers only to the hosts KOTI_HOSTS names' do
      expect(hosts('KOTI_HOSTS' => 'koti.example.test,192.0.2.10')).to eq('["koti.example.test", "192.0.2.10"]')
    end

    it 'checks no host when KOTI_HOSTS is unset' do
      expect(hosts('KOTI_HOSTS' => nil)).to eq('[]')
    end
  end
end
