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

    it 'removes the tmp queue after job is done' do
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
  end

  context 'when the source queue holds a payload that cannot be decoded' do
    before do
      Resque.redis.rpush('queue:main', '{not json')
      Resque.enqueue SomeJob, 'three', 'four'
    end

    it 'skips the payload when searching jobs' do
      expect(described_class.search_jobs(:main, SomeJob).map { |job| job['args'] }).to eq([%w[one two], %w[three four]])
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
