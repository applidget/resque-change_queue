# frozen_string_literal: true
require 'spec_helper'
require 'rack/test'

class ServerSpecJob
  @queue = :main
  def self.perform(arg1, arg2); end
end

describe Resque::ChangeQueue::Server do
  include Rack::Test::Methods

  let(:app) { Resque::Server.new }

  before(:each) do
    Resque.enqueue ServerSpecJob, 'one', 'two'
    Resque.enqueue ServerSpecJob, 'other', 'two'
  end

  it 'adds the ChangeQueue tab to resque-web' do
    expect(Resque::Server.tabs).to include('ChangeQueue')
  end

  describe 'GET /changequeue' do
    it 'renders the search form with the existing queues' do
      get '/changequeue'

      expect(last_response.status).to eq(200)
      expect(last_response.body).to include('/changequeue/jobs')
      expect(last_response.body).to include('<option>main</option>')
    end
  end

  describe 'GET /changequeue/jobs' do
    it 'lists only the jobs matching the class and the arguments' do
      get '/changequeue/jobs', queue: 'main', classname: 'ServerSpecJob', args: { '0' => 'one', '1' => '' }

      expect(last_response.status).to eq(200)
      expect(last_response.body).to include('[&quot;one&quot;, &quot;two&quot;]')
      expect(last_response.body).not_to include('other')
    end

    it 'escapes the class, the queues and the job class it renders' do
      Resque.push('<b>queue</b>', 'class' => '<i>Job</i>', 'args' => [])

      get '/changequeue/jobs', queue: '<b>queue</b>', classname: '<i>Job</i>"><script>alert(1)</script>'

      expect(last_response.status).to eq(200)
      expect(last_response.body).not_to include('<script>alert(1)</script>')
      expect(last_response.body).not_to include('<b>queue</b>')
      expect(last_response.body).not_to include('<i>Job</i>')
      expect(last_response.body).to include('&lt;script&gt;alert(1)&lt;/script&gt;')
    end
  end

  describe 'GET /changequeue with a queue name holding markup' do
    it 'escapes the queue names' do
      Resque.push('<b>queue</b>', 'class' => 'ServerSpecJob', 'args' => [])

      get '/changequeue'

      expect(last_response.body).not_to include('<b>queue</b>')
      expect(last_response.body).to include('&lt;b&gt;queue&lt;/b&gt;')
    end
  end

  describe 'POST /changequeue/move_jobs' do
    let(:params) do
      { source_queue: 'main', queue: 'low', classname: 'ServerSpecJob', b64_args: Base64.encode64(['one'].to_json) }
    end

    it 'moves the matching jobs when posted from resque-web itself' do
      post '/changequeue/move_jobs', params, 'HTTP_SEC_FETCH_SITE' => 'same-origin'

      expect(last_response.status).to eq(302)
      expect(last_response.location).to end_with('/changequeue')
      expect(Resque.peek(:low, 0, 10).map { |job| job['args'] }).to eq([%w[one two]])
      expect(Resque.peek(:main, 0, 10).map { |job| job['args'] }).to eq([%w[other two]])
    end

    it 'redirects to the search page under the path resque-web is mounted at' do
      post '/changequeue/move_jobs', params, 'HTTP_SEC_FETCH_SITE' => 'same-origin', 'SCRIPT_NAME' => '/admin/jobs'

      expect(last_response.location).to end_with('/admin/jobs/changequeue')
    end
  end
end
