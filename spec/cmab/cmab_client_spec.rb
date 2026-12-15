# frozen_string_literal: true

#
#    Copyright 2025, 2026 Optimizely and contributors
#
#    Licensed under the Apache License, Version 2.0 (the "License");
#    you may not use this file except in compliance with the License.
#    You may obtain a copy of the License at
#
#    http://www.apache.org/licenses/LICENSE-2.0
#
#    Unless required by applicable law or agreed to in writing, software
#    distributed under the License is distributed on an "AS IS" BASIS,
#    WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
#    See the License for the specific language governing permissions and
#    limitations under the License.
#
require 'spec_helper'
require 'optimizely/logger'
require 'optimizely/cmab/cmab_client'
require 'webmock/rspec'

describe Optimizely::DefaultCmabClient do
  let(:spy_logger) { spy('logger') }
  let(:retry_config) { Optimizely::CmabRetryConfig.new(max_retries: 3, initial_backoff: 0.01, max_backoff: 1, backoff_multiplier: 2) }
  let(:rule_id) { 'test_rule' }
  let(:user_id) { 'user123' }
  let(:attributes) { {'attr1': 'value1', 'attr2': 'value2'} }
  let(:cmab_uuid) { 'uuid-1234' }
  let(:expected_url) { "https://prediction.cmab.optimizely.com/predict/#{rule_id}" }
  let(:expected_body_for_webmock) do
    {
      instances: [{
        visitorId: user_id,
        experimentId: rule_id,
        attributes: [
          {'id' => 'attr1', 'value' => 'value1', 'type' => 'custom_attribute'},
          {'id' => 'attr2', 'value' => 'value2', 'type' => 'custom_attribute'}
        ],
        cmabUUID: cmab_uuid
      }]
    }.to_json
  end
  let(:expected_headers) { {'Content-Type' => 'application/json'} }

  before do
    allow(Kernel).to receive(:sleep)
    WebMock.disable_net_connect!
  end

  after do
    RSpec::Mocks.space.proxy_for(spy_logger).reset
    WebMock.reset!
    WebMock.allow_net_connect!
  end

  context 'when client is configured without retries' do
    let(:client) { described_class.new(http_client: nil, retry_config: Optimizely::CmabRetryConfig.new(max_retries: 0), logger: spy_logger) }

    it 'should return the variation id on success' do
      WebMock.stub_request(:post, expected_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return(status: 200, body: {'predictions' => [{'variation_id' => 'abc123'}]}.to_json, headers: {'Content-Type' => 'application/json'})

      result = client.fetch_decision(rule_id, user_id, attributes, cmab_uuid)

      expect(result).to eq('abc123')
      expect(WebMock).to have_requested(:post, expected_url)
                     .with(body: expected_body_for_webmock, headers: expected_headers).once
      expect(Kernel).not_to have_received(:sleep)
    end

    it 'should raise error on http client exception' do
      WebMock.stub_request(:post, expected_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_raise(StandardError.new('Connection error'))

      expect do
        client.fetch_decision(rule_id, user_id, attributes, cmab_uuid)
      end.to raise_error(Optimizely::CmabFetchError, /Connection error/)

      expect(WebMock).to have_requested(:post, expected_url)
                     .with(body: expected_body_for_webmock, headers: expected_headers).once
      expect(spy_logger).to have_received(:log).with(Logger::ERROR, a_string_including('Connection error'))
      expect(Kernel).not_to have_received(:sleep)
    end

    it 'should raise error on non success status' do
      WebMock.stub_request(:post, expected_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return(status: 500)

      expect do
        client.fetch_decision(rule_id, user_id, attributes, cmab_uuid)
      end.to raise_error(Optimizely::CmabFetchError, /500/)

      expect(WebMock).to have_requested(:post, expected_url)
                     .with(body: expected_body_for_webmock, headers: expected_headers).once
      expect(spy_logger).to have_received(:log).with(Logger::ERROR, a_string_including('500'))
      expect(Kernel).not_to have_received(:sleep)
    end

    it 'should raise error on invalid json response' do
      WebMock.stub_request(:post, expected_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return(status: 200, body: 'this is not json', headers: {'Content-Type' => 'text/plain'})

      expect do
        client.fetch_decision(rule_id, user_id, attributes, cmab_uuid)
      end.to raise_error(Optimizely::CmabInvalidResponseError, /Invalid CMAB fetch response/)

      expect(WebMock).to have_requested(:post, expected_url)
                     .with(body: expected_body_for_webmock, headers: expected_headers).once
      expect(spy_logger).to have_received(:log).with(Logger::ERROR, a_string_including('Invalid CMAB fetch response'))
      expect(Kernel).not_to have_received(:sleep)
    end

    it 'should raise error on invalid response structure' do
      WebMock.stub_request(:post, expected_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return(status: 200, body: {'no_predictions' => []}.to_json, headers: {'Content-Type' => 'application/json'})

      expect do
        client.fetch_decision(rule_id, user_id, attributes, cmab_uuid)
      end.to raise_error(Optimizely::CmabInvalidResponseError, /Invalid CMAB fetch response/)

      expect(WebMock).to have_requested(:post, expected_url)
                     .with(body: expected_body_for_webmock, headers: expected_headers).once
      expect(spy_logger).to have_received(:log).with(Logger::ERROR, a_string_including('Invalid CMAB fetch response'))
      expect(Kernel).not_to have_received(:sleep)
    end
  end

  context 'when client is configured with retries' do
    let(:client_with_retry) { described_class.new(http_client: nil, retry_config: retry_config, logger: spy_logger) }

    it 'should return the variation id on first try' do
      WebMock.stub_request(:post, expected_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return(status: 200, body: {'predictions' => [{'variation_id' => 'abc123'}]}.to_json, headers: {'Content-Type' => 'application/json'})

      result = client_with_retry.fetch_decision(rule_id, user_id, attributes, cmab_uuid)

      expect(result).to eq('abc123')
      expect(WebMock).to have_requested(:post, expected_url)
                     .with(body: expected_body_for_webmock, headers: expected_headers).once
      expect(Kernel).not_to have_received(:sleep)
    end

    it 'should return the variation id on third try' do
      WebMock.stub_request(:post, expected_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return({status: 500},
                        {status: 500},
                        {status: 200, body: {'predictions' => [{'variation_id' => 'xyz456'}]}.to_json, headers: {'Content-Type' => 'application/json'}})

      result = client_with_retry.fetch_decision(rule_id, user_id, attributes, cmab_uuid)

      expect(result).to eq('xyz456')
      expect(WebMock).to have_requested(:post, expected_url)
                     .with(body: expected_body_for_webmock, headers: expected_headers).times(3)

      expect(spy_logger).to have_received(:log).with(Logger::INFO, 'Retrying CMAB request (attempt 1) after 0.01 seconds...').once
      expect(spy_logger).to have_received(:log).with(Logger::INFO, 'Retrying CMAB request (attempt 2) after 0.02 seconds...').once
      expect(spy_logger).not_to have_received(:log).with(Logger::INFO, a_string_including('Retrying CMAB request (attempt 3)'))

      expect(Kernel).to have_received(:sleep).with(0.01).once
      expect(Kernel).to have_received(:sleep).with(0.02).once
      expect(Kernel).not_to have_received(:sleep).with(0.04)
    end

    it 'should exhaust all retry attempts' do
      WebMock.stub_request(:post, expected_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return({status: 500},
                        {status: 500},
                        {status: 500},
                        {status: 500})

      expect do
        client_with_retry.fetch_decision(rule_id, user_id, attributes, cmab_uuid)
      end.to raise_error(Optimizely::CmabFetchError)

      expect(WebMock).to have_requested(:post, expected_url)
                     .with(body: expected_body_for_webmock, headers: expected_headers).times(4)

      expect(spy_logger).to have_received(:log).with(Logger::INFO, 'Retrying CMAB request (attempt 1) after 0.01 seconds...').once
      expect(spy_logger).to have_received(:log).with(Logger::INFO, 'Retrying CMAB request (attempt 2) after 0.02 seconds...').once
      expect(spy_logger).to have_received(:log).with(Logger::INFO, 'Retrying CMAB request (attempt 3) after 0.04 seconds...').once

      expect(Kernel).to have_received(:sleep).with(0.01).once
      expect(Kernel).to have_received(:sleep).with(0.02).once
      expect(Kernel).to have_received(:sleep).with(0.04).once

      expect(spy_logger).to have_received(:log).with(Logger::ERROR, a_string_including('Max retries exceeded for CMAB request'))
    end
  end

  context 'when custom prediction endpoint is configured' do
    let(:custom_endpoint) { 'https://custom.endpoint.com/predict/%s' }
    let(:custom_url) { 'https://custom.endpoint.com/predict/test_rule' }
    let(:client_with_custom_endpoint) { described_class.new(http_client: nil, retry_config: Optimizely::CmabRetryConfig.new(max_retries: 0), logger: spy_logger, prediction_endpoint: custom_endpoint) }

    it 'should use the custom prediction endpoint' do
      WebMock.stub_request(:post, custom_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return(status: 200, body: {'predictions' => [{'variation_id' => 'custom123'}]}.to_json, headers: {'Content-Type' => 'application/json'})

      result = client_with_custom_endpoint.fetch_decision(rule_id, user_id, attributes, cmab_uuid)

      expect(result).to eq('custom123')
      expect(WebMock).to have_requested(:post, custom_url)
                     .with(body: expected_body_for_webmock, headers: expected_headers).once
    end
  end

  context 'when no prediction endpoint is provided' do
    let(:client_with_default) { described_class.new(http_client: nil, retry_config: Optimizely::CmabRetryConfig.new(max_retries: 0), logger: spy_logger, prediction_endpoint: nil) }

    it 'should use the default prediction endpoint' do
      WebMock.stub_request(:post, expected_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return(status: 200, body: {'predictions' => [{'variation_id' => 'default123'}]}.to_json, headers: {'Content-Type' => 'application/json'})

      result = client_with_default.fetch_decision(rule_id, user_id, attributes, cmab_uuid)

      expect(result).to eq('default123')
      expect(WebMock).to have_requested(:post, expected_url)
                     .with(body: expected_body_for_webmock, headers: expected_headers).once
    end
  end

  context 'when empty string prediction endpoint is provided' do
    let(:client_with_empty_endpoint) { described_class.new(http_client: nil, retry_config: Optimizely::CmabRetryConfig.new(max_retries: 0), logger: spy_logger, prediction_endpoint: '') }

    it 'should fall back to the default prediction endpoint' do
      WebMock.stub_request(:post, expected_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return(status: 200, body: {'predictions' => [{'variation_id' => 'fallback123'}]}.to_json, headers: {'Content-Type' => 'application/json'})

      result = client_with_empty_endpoint.fetch_decision(rule_id, user_id, attributes, cmab_uuid)

      expect(result).to eq('fallback123')
      expect(WebMock).to have_requested(:post, expected_url)
                     .with(body: expected_body_for_webmock, headers: expected_headers).once
    end

    it 'should use the region endpoint' do
      eu_url = "https://eu.prediction.cmab.optimizely.com/predict/#{rule_id}"
      WebMock.stub_request(:post, eu_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return(status: 200, body: {'predictions' => [{'variation_id' => 'eu123'}]}.to_json, headers: {'Content-Type' => 'application/json'})

      result = client_with_empty_endpoint.fetch_decision(rule_id, user_id, attributes, cmab_uuid, region: 'EU')

      expect(result).to eq('eu123')
      expect(WebMock).to have_requested(:post, eu_url).once
    end
  end

  context 'when selecting the prediction endpoint by region' do
    let(:client) { described_class.new(http_client: nil, retry_config: Optimizely::CmabRetryConfig.new(max_retries: 0), logger: spy_logger) }
    let(:us_url) { "https://prediction.cmab.optimizely.com/predict/#{rule_id}" }
    let(:eu_url) { "https://eu.prediction.cmab.optimizely.com/predict/#{rule_id}" }
    let(:success_response) { {status: 200, body: {'predictions' => [{'variation_id' => 'abc123'}]}.to_json, headers: {'Content-Type' => 'application/json'}} }

    before do
      WebMock.stub_request(:post, us_url).with(body: expected_body_for_webmock, headers: expected_headers).to_return(success_response)
      WebMock.stub_request(:post, eu_url).with(body: expected_body_for_webmock, headers: expected_headers).to_return(success_response)
    end

    it 'should use the US endpoint when no region is given' do
      expect(client.fetch_decision(rule_id, user_id, attributes, cmab_uuid)).to eq('abc123')

      expect(WebMock).to have_requested(:post, us_url).once
      expect(WebMock).not_to have_requested(:post, eu_url)
    end

    it 'should use the US endpoint for region US' do
      expect(client.fetch_decision(rule_id, user_id, attributes, cmab_uuid, region: 'US')).to eq('abc123')

      expect(WebMock).to have_requested(:post, us_url).once
      expect(WebMock).not_to have_requested(:post, eu_url)
    end

    it 'should use the EU endpoint for region EU' do
      expect(client.fetch_decision(rule_id, user_id, attributes, cmab_uuid, region: 'EU')).to eq('abc123')

      expect(WebMock).to have_requested(:post, eu_url).once
      expect(WebMock).not_to have_requested(:post, us_url)
    end

    it 'should match the region case-insensitively' do
      expect(client.fetch_decision(rule_id, user_id, attributes, cmab_uuid, region: 'eu')).to eq('abc123')

      expect(WebMock).to have_requested(:post, eu_url).once
      expect(WebMock).not_to have_requested(:post, us_url)
    end

    it 'should fall back to the default endpoint for an unknown region' do
      expect(client.fetch_decision(rule_id, user_id, attributes, cmab_uuid, region: 'APAC')).to eq('abc123')

      expect(WebMock).to have_requested(:post, us_url).once
      expect(WebMock).not_to have_requested(:post, eu_url)
    end

    it 'should fall back to the default endpoint for a nil region' do
      expect(client.fetch_decision(rule_id, user_id, attributes, cmab_uuid, region: nil)).to eq('abc123')

      expect(WebMock).to have_requested(:post, us_url).once
      expect(WebMock).not_to have_requested(:post, eu_url)
    end

    it 'should use the region endpoint on every retry attempt' do
      retry_client = described_class.new(http_client: nil, retry_config: retry_config, logger: spy_logger)
      WebMock.stub_request(:post, eu_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return({status: 500}, success_response)

      expect(retry_client.fetch_decision(rule_id, user_id, attributes, cmab_uuid, region: 'EU')).to eq('abc123')

      expect(WebMock).to have_requested(:post, eu_url).twice
      expect(WebMock).not_to have_requested(:post, us_url)
    end
  end

  context 'when a custom prediction endpoint is configured with a region' do
    let(:custom_endpoint) { 'https://custom.endpoint.com/predict/%s' }
    let(:custom_url) { "https://custom.endpoint.com/predict/#{rule_id}" }
    let(:client) { described_class.new(http_client: nil, retry_config: Optimizely::CmabRetryConfig.new(max_retries: 0), logger: spy_logger, prediction_endpoint: custom_endpoint) }

    before do
      WebMock.stub_request(:post, custom_url)
             .with(body: expected_body_for_webmock, headers: expected_headers)
             .to_return(status: 200, body: {'predictions' => [{'variation_id' => 'custom123'}]}.to_json, headers: {'Content-Type' => 'application/json'})
    end

    it 'should use the custom endpoint instead of the EU endpoint' do
      expect(client.fetch_decision(rule_id, user_id, attributes, cmab_uuid, region: 'EU')).to eq('custom123')

      expect(WebMock).to have_requested(:post, custom_url).once
    end

    it 'should use the custom endpoint when no region is given' do
      expect(client.fetch_decision(rule_id, user_id, attributes, cmab_uuid)).to eq('custom123')

      expect(WebMock).to have_requested(:post, custom_url).once
    end
  end
end
