# frozen_string_literal: true

require "rubocop"

module RuboCop
  module Cop
    module PbtSorbet
      # Randomness must come from pbt.
      class NoRandomness < Base
        MSG = "Randomness comes from pbt; do not use `%<what>s`."

        def_node_matcher :bare_rand?, "(send nil? {:rand :srand} ...)"
        def_node_matcher :time_now?, "(send (const {nil? cbase} :Time) :now ...)"
        def_node_matcher :random_const?, "(const {nil? cbase} {:Random :SecureRandom})"

        def on_send(node)
          what = (node.source if bare_rand?(node) || time_now?(node))
          add_offense(node, message: format(MSG, what: what)) if what
        end

        def on_const(node)
          add_offense(node, message: format(MSG, what: node.source)) if random_const?(node)
        end
      end
    end
  end
end
