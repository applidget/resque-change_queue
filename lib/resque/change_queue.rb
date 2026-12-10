# frozen_string_literal: true

require 'resque/change_queue/version'
require 'resque'
require 'resque/server'

module Resque
  module ChangeQueue
    PAGE_SIZE = 100

    module_function

    def change_queue(from_queue, to_queue, klass, args = [])
      tmp_queue = "operation:#{SecureRandom.uuid}"
      moved_count = 0
      while (job = Resque.pop(from_queue))
        matching = matching_job?(job, klass, args)
        moved_count += 1 if matching
        Resque.push(matching ? to_queue : tmp_queue, job)
      end
      restore_queue(tmp_queue, from_queue)
      moved_count
    end

    def restore_queue(tmp_queue, queue)
      while (job = Resque.pop(tmp_queue))
        Resque.push(queue, job)
      end
      Resque.remove_queue(tmp_queue)
    end

    def search_jobs(queue, klass, args = [], start = 0, count = 100)
      matched_jobs = []
      loop do
        page = Resque.peek(queue, start, PAGE_SIZE)
        matched_jobs.concat(page.select { |job| matching_job?(job, klass, args) })
        break if matched_jobs.count >= count || page.count < PAGE_SIZE

        start += PAGE_SIZE
      end
      matched_jobs.first(count)
    end

    def matching_job?(job, klass, args)
      job['class'] == klass.to_s && match_args(job['args'], args)
    end

    def match_args(job_args, criteria_args)
      criteria_args.each_with_index.all? do |item, index|
        item.nil? || job_args[index] == item
      end
    end
  end
end
require 'resque/change_queue/server'
