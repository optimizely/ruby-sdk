# frozen_string_literal: true

require 'spec_helper'
require 'rspec'

RSpec.describe Optimizely::BaseUserProfileService do
  # spec_helper loads the SDK with `require 'optimizely'` only, so these
  # examples fail if the entrypoint stops loading the base class.
  let(:subclass) do
    Class.new(described_class) do
      def initialize
        super
        @profiles = {}
      end

      def lookup(user_id)
        @profiles[user_id]
      end

      def save(user_profile)
        @profiles[user_profile[:user_id]] = user_profile
      end
    end
  end

  let(:user_id) { 'test_user' }
  let(:user_profile) do
    {
      user_id: user_id,
      experiment_bucket_map: {'111127' => {variation_id: '111128'}}
    }
  end

  it 'is defined by requiring only optimizely' do
    expect(defined?(Optimizely::BaseUserProfileService)).to eq('constant')
  end

  describe 'the base class' do
    it 'responds to lookup and save' do
      expect(described_class.instance_methods).to include(:lookup, :save)
    end

    it 'returns nil from lookup and save' do
      expect(described_class.new.lookup(user_id)).to be_nil
      expect(described_class.new.save(user_profile)).to be_nil
    end
  end

  describe 'a subclass' do
    it 'can override lookup and save' do
      service = subclass.new
      expect(service.lookup(user_id)).to be_nil

      service.save(user_profile)
      expect(service.lookup(user_id)).to eq(user_profile)
    end

    it 'can be used as the user profile service of the user profile tracker' do
      service = subclass.new
      tracker = Optimizely::UserProfileTracker.new(user_id, service)

      tracker.load_user_profile
      tracker.update_user_profile('111127', '111128')
      tracker.save_user_profile

      expect(service.lookup(user_id)).to eq(user_profile)
    end
  end

  describe 'a duck-typed service that does not subclass the base class' do
    let(:duck_typed_service) do
      Class.new do
        attr_reader :saved_profiles

        def initialize
          @saved_profiles = []
        end

        def lookup(_user_id)
          nil
        end

        def save(user_profile)
          @saved_profiles << user_profile
        end
      end.new
    end

    it 'still works as the user profile service' do
      tracker = Optimizely::UserProfileTracker.new(user_id, duck_typed_service)

      tracker.load_user_profile
      tracker.update_user_profile('111127', '111128')
      tracker.save_user_profile

      expect(duck_typed_service.saved_profiles).to eq([user_profile])
    end
  end
end
