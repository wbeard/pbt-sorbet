# frozen_string_literal: true

require "rubocop"

module RuboCop
  module Cop
    module PbtSorbet
      # No reflection into pbt objects.
      class NoPbtMetaprogramming < Base
        MSG = "Do not use `%<method>s` on pbt objects."
        METHODS = %i[send __send__ public_send instance_variable_get const_get].freeze

        def on_send(node)
          return unless METHODS.include?(node.method_name) && pbt_rooted?(node.receiver)

          add_offense(node, message: format(MSG, method: node.method_name))
        end
        alias on_csend on_send

        private

        # Receiver chain ends in a `Pbt` constant (Pbt, Pbt::X, Pbt.integer.map { }, ...).
        def pbt_rooted?(node)
          loop do
            node = node.send_node if node.respond_to?(:send_node)
            break unless node&.call_type?

            node = node.receiver
          end
          node = node.namespace while node&.const_type? && node.namespace
          node&.const_type? && node.short_name == :Pbt
        end
      end
    end
  end
end
