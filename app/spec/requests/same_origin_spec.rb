# frozen_string_literal: true

RSpec.describe 'Same origin' do
  let(:studio) { JSON.parse(Rails.root.join('../catalog/examples/studio.json').read) }
  let(:json) { { 'Content-Type' => 'application/json' } }

  before do
    User.create!(email_address: 'ana@example.test', password: 'correct horse')
    post '/api/session', params: { email_address: 'ana@example.test', password: 'correct horse' }, as: :json
  end

  def put_plan(headers = {}) = put('/api/plan', params: studio.to_json, headers: json.merge(headers))

  it 'refuses a write another site sends', :aggregate_failures do
    expect { put_plan('Sec-Fetch-Site' => 'cross-site') }.not_to change(Plan, :count)
    expect(response).to have_http_status(:forbidden)
  end

  it 'refuses a write another app of the same host sends' do
    put_plan('Sec-Fetch-Site' => 'same-site')
    expect(response).to have_http_status(:forbidden)
  end

  it 'refuses a write another port of the same host sends' do
    put_plan('Origin' => 'http://www.example.com:8080')
    expect(response).to have_http_status(:forbidden)
  end

  it 'accepts a write from the same origin' do
    put_plan('Origin' => 'http://www.example.com')
    expect(response).to have_http_status(:ok)
  end

  it 'lets Sec-Fetch-Site decide behind a TLS proxy, whatever the Origin scheme' do
    put_plan('Sec-Fetch-Site' => 'same-origin', 'Origin' => 'https://www.example.com')
    expect(response).to have_http_status(:ok)
  end

  it 'accepts a write the browser marks as typed by the user' do
    put_plan('Sec-Fetch-Site' => 'none')
    expect(response).to have_http_status(:ok)
  end

  it 'accepts a write that carries neither Origin nor Sec-Fetch-Site' do
    put_plan
    expect(response).to have_http_status(:ok)
  end

  it 'accepts a read another site sends' do
    get '/api/session', headers: { 'Sec-Fetch-Site' => 'cross-site' }
    expect(response).to have_http_status(:ok)
  end

  it 'accepts a sign-out with no body and no content type' do
    delete '/api/session'
    expect(response).to have_http_status(:no_content)
  end

  it 'refuses a body that is not JSON' do
    put '/api/plan', params: 'document=x', headers: { 'Content-Type' => 'application/x-www-form-urlencoded' }
    expect(response).to have_http_status(:unsupported_media_type)
  end
end
