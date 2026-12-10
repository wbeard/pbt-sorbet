# typed: false
# frozen_string_literal: true

module PbtSorbet
  # One generated call: receiver (nil for bound methods), positional and keyword arguments.
  Args = Data.define(:receiver, :positional, :keywords) do
    def call(meth)
      target = meth.is_a?(UnboundMethod) ? meth.bind(receiver) : meth
      target.call(*positional, **keywords)
    end

    # pbt prints the minimal counterexample with this, so a failing Args reads like the call that failed.
    def inspect
      "#{receiver&.inspect}.(#{[*positional.map(&:inspect), *keywords.map { |k, v| "#{k}: #{v.inspect}" }].join(", ")})"
    end
  end
end
