# frozen_string_literal: true

require 'spec_helper'
require 'resque'
require 'resque/change_queue'

class SomeJob
  @queue = :main
  def self.perform(arg1, arg2); end
end

class SomeOtherJob
  @queue = :main
  def self.perform(arg1, arg2); end
end

describe Resque::ChangeQueue do
  before do
    Resque.enqueue SomeJob, 'one', 'two'
  end

  context 'when no other job is present' do
    it 'moves 1 job from one queue to another' do
      described_class.change_queue(:main, :low, SomeJob)
      expect(Resque.size(:main)).to eq(0)
      expect(Resque.size(:low)).to eq(1)
    end

    it 'leaves only the source and the target queues' do
      described_class.change_queue(:main, :low, SomeJob)
      expect(Resque.queues.count).to eq(2)
    end
  end

  context 'when other jobs are present in source queue' do
    it 'does not move other jobs' do
      Resque.enqueue SomeOtherJob, 'one', 'two'
      described_class.change_queue(:main, :low, SomeJob)
      expect(Resque.size(:main)).to eq(1)
      expect(Resque.size(:low)).to eq(1)
    end

    it 'keeps the other jobs in their order and returns the number of moved jobs' do
      Resque.enqueue SomeOtherJob, 'first', 'other'
      Resque.enqueue SomeJob, 'three', 'four'
      Resque.enqueue SomeOtherJob, 'second', 'other'

      expect(described_class.change_queue(:main, :low, SomeJob)).to eq(2)
      expect(Resque.peek(:main, 0, 10).map { |job| job['args'] }).to eq([%w[first other], %w[second other]])
      expect(Resque.peek(:low, 0, 10).map { |job| job['args'] }).to eq([%w[one two], %w[three four]])
    end
  end

  describe '.shift_head' do
    let(:head) { Resque.redis.lindex('queue:main', 0) }

    before { Resque.enqueue SomeOtherJob, 'next', 'job' }

    it 'moves a matched head to the target queue and registers it' do
      expect(described_class.shift_head(head, :main, :low, true)).to eq(1)
      expect(Resque.redis.lrange('queue:low', 0, -1)).to eq([head])
      expect(Resque.peek(:main, 0, 10).map { |job| job['args'] }).to eq([%w[next job]])
      expect(Resque.queues).to include('low')
    end

    it 'rotates an unmatched head to the tail of the source queue' do
      expect(described_class.shift_head(head, :main, :low, false)).to eq(1)
      expect(Resque.peek(:main, 0, 10).map { |job| job['args'] }).to eq([%w[next job], %w[one two]])
      expect(Resque.size(:low)).to eq(0)
    end

    it 'leaves both queues untouched when a worker already took the expected head' do
      taken = head
      Resque.pop(:main)

      expect(described_class.shift_head(taken, :main, :low, true)).to eq(0)
      expect(Resque.peek(:main, 0, 10).map { |job| job['args'] }).to eq([%w[next job]])
      expect(Resque.size(:low)).to eq(0)
    end
  end

  context 'when a worker takes the head after the move counted the queue' do
    before do
      %w[b c d].each { |name| Resque.enqueue SomeOtherJob, name, 'other' }
      allow(Resque.redis).to receive(:llen).and_wrap_original do |original, *arguments|
        original.call(*arguments).tap { Resque.pop(:main) }
      end
    end

    it 'visits every remaining job once and keeps them in their order' do
      described_class.change_queue(:main, :low, SomeJob)

      expect(Resque.peek(:main, 0, 10).map { |job| job['args'] }).to eq([%w[b other], %w[c other], %w[d other]])
    end
  end

  context 'when another move rotates the head before the script runs' do
    before do
      Resque.enqueue SomeOtherJob, 'first', 'other'
      rotated = false
      allow(Resque.redis).to receive(:lindex).and_wrap_original do |original, *arguments|
        original.call(*arguments).tap do
          Resque.redis.rpush('queue:main', Resque.redis.lpop('queue:main')) unless rotated
          rotated = true
        end
      end
    end

    it 'still moves every matching job' do
      expect(described_class.change_queue(:main, :low, SomeJob)).to eq(1)
      expect(Resque.peek(:low, 0, 10).map { |job| job['args'] }).to eq([%w[one two]])
      expect(Resque.peek(:main, 0, 10).map { |job| job['args'] }).to eq([%w[first other]])
    end
  end

  context 'when the source queue holds a payload that cannot be decoded' do
    before do
      Resque.redis.rpush('queue:main', '{not json')
      Resque.enqueue SomeJob, 'three', 'four'
    end

    it 'leaves the payload in the source queue and moves the matching jobs' do
      described_class.change_queue(:main, :low, SomeJob)

      expect(Resque.redis.lrange('queue:main', 0, -1)).to eq(['{not json'])
      expect(Resque.peek(:low, 0, 10).map { |job| job['args'] }).to eq([%w[one two], %w[three four]])
      expect(Resque.queues).to contain_exactly('main', 'low')
    end

    it 'skips the payload when searching jobs' do
      expect(described_class.search_jobs(:main, SomeJob).map { |job| job['args'] }).to eq([%w[one two], %w[three four]])
    end
  end

  context 'when the source queue holds JSON that is not a job' do
    before do
      Resque.redis.rpush('queue:main', '1')
      Resque.redis.rpush('queue:main', '[]')
      Resque.redis.rpush('queue:main', '{"class":"SomeJob"}')
      Resque.enqueue SomeJob, 'three', 'four'
    end

    it 'leaves those payloads in the source queue and moves the matching jobs' do
      described_class.change_queue(:main, :low, SomeJob, ['one'])

      expect(Resque.redis.lrange('queue:main', 0, 2)).to eq(['1', '[]', '{"class":"SomeJob"}'])
      expect(Resque.peek(:main, 3)['args']).to eq(%w[three four])
      expect(Resque.peek(:low, 0, 10).map { |job| job['args'] }).to eq([%w[one two]])
    end

    it 'skips those payloads when searching jobs' do
      expect(described_class.search_jobs(:main, SomeJob, ['three']).map { |job| job['args'] }).to eq([%w[three four]])
    end
  end

  context 'when filters are used' do
    it 'moves only those whose parameters match filters' do
      Resque.enqueue SomeJob, 'one', 'three'
      described_class.change_queue(:main, :low, SomeJob, %w[one two])
      expect(Resque.size(:main)).to eq(1)
      expect(Resque.size(:low)).to eq(1)
    end

    it 'moves jobs even if one argument filtered and more arguments in jobs' do
      Resque.enqueue SomeJob, 'other', 'two'
      described_class.change_queue(:main, :low, SomeJob, ['one'])
      expect(Resque.size(:main)).to eq(1)
      expect(Resque.size(:low)).to eq(1)
    end

    it 'moves jobs filtered by second argument' do
      Resque.enqueue SomeJob, 'other', 'two'
      described_class.change_queue(:main, :low, SomeJob, [nil, 'two'])
      expect(Resque.size(:main)).to eq(0)
      expect(Resque.size(:low)).to eq(2)
    end
  end

  context 'when querying a queue based on parameters' do
    it 'outputs exactly 100 jobs when parameter not specified' do
      103.times do
        Resque.enqueue SomeJob, 'other', 'two'
      end
      results = described_class.search_jobs(:main, SomeJob)
      expect(results.count).to eq(100)
    end

    it 'outputs only 10 jobs' do
      11.times do
        Resque.enqueue SomeJob, 'other', 'two'
      end
      results = described_class.search_jobs(:main, SomeJob, [], 0, 10)
      expect(results.count).to eq(10)
    end

    it 'outputs only jobs with the right class' do
      876.times do |cpt|
        Resque.enqueue SomeOtherJob, 'other', cpt
      end

      10.times do
        Resque.enqueue SomeJob, 'other', 'so ?'
      end

      results = described_class.search_jobs(:main, SomeJob)
      expect(results.count).to eq(11)
    end

    context 'with jobs of another class and differing params' do
      before do
        876.times { |cpt| Resque.enqueue SomeOtherJob, 'other', cpt }
        10.times { Resque.enqueue SomeJob, 'other', 'so ?' }
        28.times { Resque.enqueue SomeJob, 'other', 'match' }
      end

      it 'outputs the jobs of the class matching the first param' do
        expect(described_class.search_jobs(:main, SomeJob, ['other']).count).to eq(38)
      end

      it 'outputs the jobs of the class matching both params' do
        expect(described_class.search_jobs(:main, SomeJob, %w[other match]).count).to eq(28)
      end
    end
  end

  describe '.match_args' do
    it 'is true when every given argument matches, skipping nil criteria' do
      expect(described_class.match_args(%w[one two three], ['one', nil, 'three'])).to be(true)
    end

    it 'is true when there is no criteria' do
      expect(described_class.match_args(['one'], [])).to be(true)
    end

    it 'is false when an argument differs' do
      expect(described_class.match_args(%w[one two], %w[one other])).to be(false)
    end
  end
end
