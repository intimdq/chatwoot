require 'rack/test'
include Rack::Test::Methods

def app
  Rails.application
end

payload = { email: 'autotest@example.com', password: 'Password123' }.to_json
header 'CONTENT_TYPE', 'application/json'
post '/auth/sign_in', payload
puts "POST /auth/sign_in -> status: #{last_response.status}"
puts '--- RESPONSE HEADERS ---'
last_response.headers.each { |k,v| puts "#{k}: #{v}" }
puts '--- RESPONSE BODY (truncated) ---'
puts last_response.body[0..2000]

access_token = last_response.headers['access-token'] || last_response.headers['Access-Token']
client = last_response.headers['client'] || last_response.headers['Client']
uid = last_response.headers['uid'] || last_response.headers['Uid']
puts "\nExtracted tokens: access-token=#{access_token.inspect}, client=#{client.inspect}, uid=#{uid.inspect}\n"

if access_token && client && uid
  header 'access-token', access_token
  header 'client', client
  header 'uid', uid
  get '/auth/validate_token'
  puts "GET /auth/validate_token -> status: #{last_response.status}"
  puts last_response.body[0..2000]

  get '/api/v1/accounts/1'
  puts "GET /api/v1/accounts/1 -> status: #{last_response.status}"
  puts last_response.body[0..2000]
else
  puts 'Tokens not present — skipping validate_token and protected API call.'
end
