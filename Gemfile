# frozen_string_literal: true

source 'https://rubygems.org'

# Specify your gem's dependencies in resque-change_queue.gemspec
gemspec

gem 'resque', ENV['RESQUE_VERSION'] if ENV['RESQUE_VERSION']

group :development, :test do
  gem 'rack-test', '~> 2.0'
  gem 'rake', '~> 13.0'
  gem 'rspec', '~> 3.0'
  gem 'rubocop', '~> 1.0'
  gem 'rubocop-rspec', '~> 3.0'
end
