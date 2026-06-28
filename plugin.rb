# frozen_string_literal: true

# name: discourse-pm-reply-only
# about: Restrict inbound email replies to private messages — reject email replies to public topics.
# version: 0.1.0
# authors: Saturday Inc
# url: https://github.com/SaturdayInc/discourse-pm-reply-only

# Why: Saturday enables reply-by-email so people can answer forum DMs (private
# messages) straight from their inbox. We do NOT want email replies to land on
# PUBLIC topics (someone casually replying to a watched-topic notification could
# accidentally post in public). Discourse's reply_by_email_enabled is global, so
# this plugin enforces the PM-only policy inside the email receiver: when an
# inbound reply targets a non-PM topic, raise ReplyNotAllowedError — Discourse
# then sends the sender its standard "you can't reply by email here" rejection.

after_initialize do
  module ::PmReplyOnly
    module ReceiverGuard
      def process_destination(destination, user, body, elided)
        if destination.is_a?(PostReplyKey)
          post = Post.with_deleted.find_by(id: destination.post_id)
          topic = post&.topic
          if topic && topic.archetype != Archetype.private_message
            raise Email::Receiver::ReplyNotAllowedError
          end
        end
        super
      end
    end
  end

  Email::Receiver.prepend(::PmReplyOnly::ReceiverGuard)
end
