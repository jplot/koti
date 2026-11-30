# frozen_string_literal: true

require 'resolv'
require 'tempfile'

# TLS server presenting a certificate the authority signed, whose subject has no CN.
class NamelessBridge
  include TestCertificates

  attr_reader :port, :ca_file

  def self.start = new.tap(&:start)

  def initialize
    ca, ca_key = certificate_authority
    @key = OpenSSL::PKey::EC.generate('prime256v1')
    @leaf = certificate('/C=NL/O=Philips Hue', @key, ca, ca_key)
    @ca_file = Tempfile.create(%w[nameless-ca .pem]).tap { |file| file.write(ca.to_pem) }.tap(&:close).path
  end

  def start
    tcp = TCPServer.new('127.0.0.1', 0)
    @port = tcp.addr[1]
    context = OpenSSL::SSL::SSLContext.new.tap do |ssl|
      ssl.cert = @leaf
      ssl.key = @key
    end
    @server = OpenSSL::SSL::SSLServer.new(tcp, context)
    @acceptor = Thread.new { serve }
  end

  def stop
    @server.close
    @acceptor.kill
    File.delete(@ca_file)
  end

  private

  def serve
    loop { @server.accept.close }
  rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
    nil
  end
end

RSpec.describe Hue::Sdk::Discovery do
  let(:dns) { Resolv::DNS }
  let(:bridge) do
    described_class::Bridge.new(name: 'Hue Bridge - 000001', host: '192.0.2.10', port: 443,
                                bridge_id: 'ECB5FAFFFE000001', model_id: 'BSB003')
  end

  def answer(service: '_hue._tcp.local', instance: 'Hue Bridge - 000001')
    full = "#{instance}.#{service}."
    message = dns::Message.new(0)
    message.add_answer("#{service}.", 10, dns::Resource::IN::PTR.new(dns::Name.create(full)))
    additional(full).each { |name, data| message.add_additional(name, 10, data) }
    message.encode
  end

  def additional(instance)
    [
      [instance, dns::Resource::IN::SRV.new(0, 0, 443, dns::Name.create('ECB5FA000001.local.'))],
      [instance, dns::Resource::IN::TXT.new('bridgeid=ecb5fafffe000001', 'modelid=BSB003')],
      ['ECB5FA000001.local.', dns::Resource::IN::A.new('192.0.2.10')]
    ]
  end

  it 'extracts a bridge from an mDNS response' do
    expect(described_class.parse(answer)).to eq([bridge])
  end

  it 'ignores answers for other services' do
    expect(described_class.parse(answer(service: '_mieleathome._tcp.local'))).to eq([])
  end

  it 'ignores packets that are not DNS messages' do
    expect(described_class.parse('not a dns message')).to eq([])
  end

  context 'with a responder on the network' do
    let(:responder) { UDPSocket.new.tap { |socket| socket.bind('127.0.0.1', 0) } }
    let(:questions) { Queue.new }
    let(:lost_queries) { 0 }

    before do
      lost = lost_queries
      Thread.new do
        lost.times { responder.recvfrom(512) }
        query, from = responder.recvfrom(512)
        questions << dns::Message.decode(query).question.map { |name, type| [name.to_s, type] }
        2.times { responder.send(answer, 0, from[3], from[1]) }
      end
    end

    after { responder.close }

    it 'asks for Hue bridges and collects each answering bridge once', :aggregate_failures do
      found = Hue::Sdk.discover(address: '127.0.0.1', port: responder.addr[1], timeout: 0.5)
      expect(found).to eq([bridge])
      expect(questions.pop).to eq([['_hue._tcp.local', dns::Resource::IN::PTR]])
    end

    context 'when the first query is lost' do
      let(:lost_queries) { 1 }

      it 'asks again one second later' do
        expect(Hue::Sdk.discover(address: '127.0.0.1', port: responder.addr[1], timeout: 1.5)).to eq([bridge])
      end
    end
  end

  it 'returns an empty list when nobody answers' do
    silent = UDPSocket.new.tap { |socket| socket.bind('127.0.0.1', 0) }
    expect(Hue::Sdk.discover(address: '127.0.0.1', port: silent.addr[1], timeout: 0.2)).to eq([])
  ensure
    silent&.close
  end

  describe '.identify' do
    let(:bridge) { FakeBridge.start(bridge_id: 'ecb5fafffe000002') }

    before { Hue::Sdk.config.ca_file = bridge.ca_file }

    after { bridge.stop }

    it 'names the bridge by its certificate, upper case, without settings or request', :aggregate_failures do
      expect(Hue::Sdk.identify('127.0.0.1', port: bridge.port)).to eq('ECB5FAFFFE000002')
      expect(Hue::Sdk.config.bridge_id).to be_nil
      expect(bridge.requests).to be_empty
    end

    it 'raises ConnectionError when nothing listens' do
      port = bridge.port
      bridge.down!
      expect { Hue::Sdk.identify('127.0.0.1', port:) }.to raise_error(Hue::Sdk::ConnectionError, /127\.0\.0\.1:#{port}/)
    end

    it 'raises ConnectionError when the address stays silent' do
      Hue::Sdk.config.open_timeout = 0.2
      silent = TCPServer.new('127.0.0.1', 0)
      expect { Timeout.timeout(3) { Hue::Sdk.identify('127.0.0.1', port: silent.addr[1]) } }
        .to raise_error(Hue::Sdk::ConnectionError)
    ensure
      silent&.close
    end

    it 'raises TLSError when the certificate carries no CN' do
      nameless = NamelessBridge.start
      Hue::Sdk.config.ca_file = nameless.ca_file
      expect { Hue::Sdk.identify('127.0.0.1', port: nameless.port) }.to raise_error(Hue::Sdk::TLSError, /no CN/)
    ensure
      nameless&.stop
    end

    it 'raises TLSError when another authority signed the certificate' do
      stranger = FakeBridge.start(foreign_ca: true)
      expect { Hue::Sdk.identify('127.0.0.1', port: stranger.port) }.to raise_error(Hue::Sdk::TLSError)
    ensure
      stranger&.stop
    end
  end
end
