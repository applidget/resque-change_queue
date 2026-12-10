# frozen_string_literal: true

require 'resque/change_queue/version'
require 'resque'
require 'resque/server'

module Resque
  module ChangeQueue
    PAGE_SIZE = 100

    SHIFT_HEAD_SCRIPT = <<~LUA
      if redis.call('LINDEX', KEYS[1], 0) ~= ARGV[1] then
        return 0
      end
      redis.call('LPOP', KEYS[1])
      if ARGV[2] == '1' then
        redis.call('SADD', KEYS[3], ARGV[3])
        redis.call('RPUSH', KEYS[2], ARGV[1])
      else
        redis.call('RPUSH', KEYS[1], ARGV[1])
      end
      return 1
    LUA

    module_function

    def change_queue(from_queue, to_queue, klass, args = [])
      moved_count = 0
      first_rotated = nil
      Resque.redis.llen(queue_key(from_queue)).times do
        payload, matched = shift_unvisited_head(from_queue, to_queue, klass, args, first_rotated)
        break if payload.nil?

        matched ? moved_count += 1 : first_rotated ||= payload
      end
      moved_count
    end

    def shift_unvisited_head(from_queue, to_queue, klass, args, first_rotated)
      loop do
        payload = Resque.redis.lindex(queue_key(from_queue), 0)
        return if payload.nil? || payload == first_rotated

        matched = matching_payload?(payload, klass, args)
        return [payload, matched] if shift_head(payload, from_queue, to_queue, matched) == 1
      end
    end

    def shift_head(payload, from_queue, to_queue, matched)
      keys = [queue_key(from_queue), queue_key(to_queue), 'queues']
      Resque.redis.eval(SHIFT_HEAD_SCRIPT, keys: keys, argv: [payload, matched ? '1' : '0', to_queue.to_s])
    end

    def queue_key(queue)
      "queue:#{queue}"
    end

    def matching_payload?(payload, klass, args)
      job = decode(payload)
      !job.nil? && matching_job?(job, klass, args)
    end

    def decode(payload)
      job = Resque.decode(payload)
      job if job.is_a?(Hash)
    rescue Resque::Helpers::DecodeException
      nil
    end

    def search_jobs(queue, klass, args = [], start = 0, count = 100)
      matched_jobs = []
      loop do
        page = Resque.data_store.peek_in_queue(queue, start, PAGE_SIZE)
        jobs = page.filter_map { |payload| decode(payload) }
        matched_jobs.concat(jobs.select { |job| matching_job?(job, klass, args) })
        break if matched_jobs.count >= count || page.count < PAGE_SIZE

        start += PAGE_SIZE
      end
      matched_jobs.first(count)
    end

    def matching_job?(job, klass, args)
      job['class'] == klass.to_s && match_args(job['args'] || [], args)
    end

    def match_args(job_args, criteria_args)
      criteria_args.each_with_index.all? do |item, index|
        item.nil? || job_args[index] == item
      end
    end
  end
end
require 'resque/change_queue/server'
