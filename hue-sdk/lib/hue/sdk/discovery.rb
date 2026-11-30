# frozen_string_literal: true

require 'openssl'
require 'resolv'
require 'socket'
require 'timeout'

module Hue
  module Sdk
    # Finds Hue bridges on the local network over mDNS, without any cloud
    # service.
    module Discovery
      # A bridge announcing itself on the local network.
      #
      # @!attribute [r] name
      #   @return [String] service instance name (+Hue Bridge - 000001+)
      # @!attribute [r] host
      #   @return [String] IPv4 address, or the +.local+ hostname when none was announced
      # @!attribute [r] port
      #   @return [Integer] HTTPS port
      # @!attribute [r] bridge_id
      #   @return [String] bridge identifier, upper case, as expected in {Configuration::Settings#bridge_id}
      # @!attribute [r] model_id
      #   @return [String] model (+BSB003+ for the Bridge Pro)
      Bridge = Data.define(:name, :host, :port, :bridge_id, :model_id)

      SERVICE = '_hue._tcp.local'
      private_constant :SERVICE

      module_function

      # Asks the network for Hue bridges and collects the answers until the
      # timeout. The query leaves from an ephemeral port, so responders answer
      # by unicast (RFC 6762, section 6.7).
      #
      # @param timeout [Numeric] seconds to listen for answers
      # @param address [String] where to send the query
      # @param port [Integer] destination port of the query
      # @return [Array<Bridge>] each answering bridge once
      # @api public
      def discover(timeout:, address:, port:)
        socket = UDPSocket.new
        listen(socket, timeout) { socket.send(query, 0, address, port) }.uniq(&:bridge_id)
      ensure
        socket&.close
      end

      # Names the bridge answering at an address by the identifier in its TLS certificate. Nothing needs
      # configuring and no HTTP request is sent; only {Configuration::Settings#ca_file} and +open_timeout+ apply.
      #
      # @param host [String] address of the bridge
      # @param port [Integer] HTTPS port of the bridge
      # @return [String] bridge identifier, upper case, as expected in {Configuration::Settings#bridge_id}
      # @raise [ConnectionError] if nothing answers at the address
      # @raise [TLSError] if the certificate is not signed by the configured authority or carries no CN
      # @api public
      def identify(host:, port:)
        endpoint = "#{host}:#{port}"
        Connection.guard(endpoint, 'bridge') do
          common_name(peer_certificate(host, port)) or raise TLSError, "#{endpoint}: certificate carries no CN"
        end
      end

      # Extracts the bridges announced in an mDNS response.
      #
      # @param packet [String] raw DNS message
      # @return [Array<Bridge>]
      # @api public
      def parse(packet)
        message = Resolv::DNS::Message.decode(packet)
        bridges(message.answer + message.additional)
      rescue Resolv::DNS::DecodeError
        []
      end

      # @return [OpenSSL::X509::Certificate, nil] the certificate the host presents, once the authority vouches for it
      # @api private
      def peer_certificate(host, port)
        Timeout.timeout(Sdk.config.open_timeout, Net::OpenTimeout) do
          # Socket.tcp ignores http_proxy: a bridge connection never goes through one.
          Socket.tcp(host, port) do |tcp|
            ssl = OpenSSL::SSL::SSLSocket.new(tcp, trusting_only_the_authority)
            ssl.connect
            ssl.peer_cert
          end
        end
      end

      # @return [OpenSSL::SSL::SSLContext] verifies the chain against the configured authority, not the host name
      # @api private
      def trusting_only_the_authority
        OpenSSL::SSL::SSLContext.new.tap do |context|
          context.verify_mode = OpenSSL::SSL::VERIFY_PEER
          context.verify_hostname = false
          context.cert_store = OpenSSL::X509::Store.new.tap { |store| store.add_file(Sdk.config.ca_file) }
        end
      end

      # @param certificate [OpenSSL::X509::Certificate, nil]
      # @return [String, nil] the subject CN, upper case
      # @api private
      def common_name(certificate) = certificate&.subject.to_a.assoc('CN')&.then { it[1].to_s.upcase }

      # @return [String] encoded PTR question for the Hue service
      # @api private
      def query
        message = Resolv::DNS::Message.new(0)
        message.add_question(SERVICE, Resolv::DNS::Resource::IN::PTR)
        message.encode
      end

      # @param socket [UDPSocket]
      # @param timeout [Numeric]
      # @yield sends the query, at each of {ask_times}
      # @return [Array<Bridge>]
      # @api private
      def listen(socket, timeout)
        start = now
        asks = ask_times(timeout)
        found = [] #: Array[Bridge]
        while (elapsed = now - start) < timeout
          yield asks.shift if asks.fetch(0, timeout) <= elapsed
          next unless socket.wait_readable([asks.fetch(0, timeout) - elapsed, 0].max)

          found.concat(parse(socket.recvfrom(9000).first))
        end
        found
      end

      # Wi-Fi does not retransmit multicast (1 discovery in 16 found nothing on
      # a real network): the query is repeated, each gap twice the previous one
      # (RFC 6762, section 5.2).
      #
      # @param timeout [Numeric]
      # @return [Array<Integer>] seconds after the start at which the query is sent: 0, 1, 3, 7…
      # @api private
      def ask_times(timeout) = Array.new(timeout.ceil) { (1 << it) - 1 }.select { it < timeout }

      # @return [Float] monotonic clock, in seconds
      # @api private
      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      # @param records [Array<Array>] every record of the message
      # @return [Array<Bridge>] one bridge per Hue service instance announced
      # @api private
      def bridges(records) = records.filter_map { |name, _, data| bridge(data.name, records) if pointer?(name, data) }

      # @return [Boolean] whether the record points to a Hue service instance
      # @api private
      def pointer?(name, data) = data.is_a?(Resolv::DNS::Resource::IN::PTR) && name.to_s == SERVICE

      # @param instance [Resolv::DNS::Name] service instance announced by the PTR record
      # @param records [Array<Array>] every record of the message
      # @return [Bridge, nil] nil when the instance lacks its SRV record
      # @api private
      def bridge(instance, records)
        srv = record(records, instance, Resolv::DNS::Resource::IN::SRV) or return
        txt = properties(records, instance)
        Bridge.new(name: instance.to_a.first.to_s, host: host(records, srv), port: srv.port,
                   bridge_id: txt['bridgeid'].to_s.upcase, model_id: txt['modelid'].to_s)
      end

      # @return [String] IPv4 address of the SRV target, or the target itself
      # @api private
      def host(records, srv) = (record(records, srv.target, Resolv::DNS::Resource::IN::A)&.address || srv.target).to_s

      # @return [Hash{String=>String}] +key=value+ pairs of the instance TXT record
      # @api private
      def properties(records, instance)
        record(records, instance, Resolv::DNS::Resource::IN::TXT)&.strings.to_a.to_h { it.split('=', 2) }
      end

      # @return [Resolv::DNS::Resource, nil] first record of that type for that name
      # @api private
      def record(records, name, type) = records.find { |owner, _, data| owner == name && data.is_a?(type) }&.last
    end
  end
end
