# frozen_string_literal: true

# name: discourse-pm-reply-only
# about: Reply-by-email is private messages only; public-topic notifications say so in the email.
# version: 0.2.0
# authors: Saturday Inc
# url: https://github.com/SaturdayInc/discourse-pm-reply-only

# Why: Saturday enables reply-by-email so people can answer forum DMs (private
# messages) straight from their inbox. We do NOT want email replies to land on
# PUBLIC topics (someone casually replying to a watched-topic notification could
# accidentally post in public). Discourse's reply_by_email_enabled is global, so
# this plugin enforces the PM-only policy inside the email receiver: when an
# inbound reply targets a non-PM topic, raise ReplyNotAllowedError — Discourse
# then sends the sender its standard "you can't reply by email here" rejection.
# ---
# The outbound half (added 0.2.0): notifications about public topics carry a
# banner saying so, and a subject that reads FORUM rather than plain Saturday.
# Without it the notification still ends with "or reply to this email to
# respond", which the receiver guard above then refuses. Discourse's email
# templates are global and its markdown pipeline strips colors, so both live
# here instead of in a translation override.

after_initialize do
  module ::PmReplyOnly
    # Inbound: reject email replies to anything that isn't a private message.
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

    # Staged users (accounts Discourse invents when someone is emailed into a thread)
    # get "Reply to this email to respond" instead of the usual instructions, from a
    # branch with no modifier hook. On a public topic that is the same false promise
    # the receiver guard refuses, so drop the flag there and let the normal path,
    # and the modifier below, answer for them too. Private messages keep it: that is
    # a staged user's only way in. The flag has exactly one other use in core, group
    # SMTP, which is private-message only, so it is untouched either way.
    module MessageBuilderGuard
      def initialize(to, opts = nil)
        if opts && opts[:only_reply_by_email] && !opts[:private_reply]
          opts = opts.merge(only_reply_by_email: false)
        end
        super(to, opts)
      end
    end

    # These addresses get the shouty subject; everyone else gets title case.
    LOUD_RECIPIENTS = %w[alex@saturdaymorning.fit michelle@saturdaymorning.fit].freeze

    BANNER_TITLE = "PUBLIC FORUM POST - Open the topic to reply."
    BANNER_BODY = "Replies sent by email are not delivered to public topics."

    BANNER_HTML = <<~HTML
      <div style="background:#FDF0D5;border-left:5px solid #E4A11B;padding:12px 14px;margin:0 0 20px">
        <div style="font-weight:bold;font-size:15px;color:#8A5A00;margin-bottom:4px">#{BANNER_TITLE}</div>
        <div style="color:#333;font-size:13px">#{BANNER_BODY}</div>
      </div>
    HTML

    module_function

    # True only for mail about a post in a public topic. Digests, password resets,
    # and PM notifications all fall through.
    def public_topic_email?(message)
      topic_id = message.header["X-Discourse-Topic-Id"]&.value
      return false if topic_id.blank?

      topic = Topic.with_deleted.find_by(id: topic_id.to_i)
      topic.present? && topic.archetype != Archetype.private_message
    end

    def loud_for?(message)
      Array(message.to).map { |address| address.to_s.downcase }.any? do |address|
        LOUD_RECIPIENTS.include?(address)
      end
    end

    # "Saturday: Title" becomes "Saturday FORUM: Title" or "Saturday Forum: Title".
    # The bracketed form is handled too, in case simple_email_subject is ever
    # turned back off.
    def brand_subject!(message)
      prefix = SiteSetting.email_prefix.presence || SiteSetting.title.to_s
      return if prefix.blank?

      word = loud_for?(message) ? "FORUM" : "Forum"
      subject = message.subject.to_s
      return if subject.start_with?("[#{prefix} #{word}]", "#{prefix} #{word}")

      message.subject =
        if subject.start_with?("[#{prefix}]")
          subject.sub("[#{prefix}]", "[#{prefix} #{word}]")
        elsif subject.start_with?("#{prefix}:")
          subject.sub("#{prefix}:", "#{prefix} #{word}:")
        else
          "#{prefix} #{word}: #{subject}"
        end
    end

    def banner_html!(message)
      part = message.html_part
      return if part.nil?

      html = part.body.to_s
      return if html.include?(BANNER_TITLE)

      # Discourse renders %{header_instructions} into this div, at the top of the
      # email body, which is exactly where the banner belongs.
      anchor = '<div class="header-instructions">'
      part.body =
        if html.include?(anchor)
          html.sub(anchor, BANNER_HTML + anchor)
        else
          html.sub(/(<body[^>]*>)/i) { "#{Regexp.last_match(1)}#{BANNER_HTML}" }
        end
    end

    def banner_text!(message)
      part = message.text_part
      return if part.nil?

      text = part.body.to_s
      return if text.include?(BANNER_TITLE)

      part.body = "#{BANNER_TITLE}\n#{BANNER_BODY}\n\n#{text}"
    end
  end

  Email::Receiver.prepend(::PmReplyOnly::ReceiverGuard)
  Email::MessageBuilder.prepend(::PmReplyOnly::MessageBuilderGuard)

  # Public-topic notifications used to close with "Visit Topic or reply to this email
  # to respond", an invitation the receiver guard above then refuses. Point them at
  # Discourse's own visit-link wording instead. Private messages keep the reply
  # instructions, which is where reply-by-email actually works. Swapping the key
  # rather than overriding the string means the copy still follows core on upgrade.
  register_modifier(:message_builder_reply_by_email) do |key, opts, _to|
    opts[:private_reply] ? key : "user_notifications.visit_link_to_respond"
  end

  # Fires after Discourse has finished styling the message and immediately before
  # delivery, so what we write here is final. Rescued so a bug in the banner can
  # never stop forum mail from going out.
  DiscourseEvent.on(:before_email_send) do |message, _email_type|
    begin
      if message.present? && ::PmReplyOnly.public_topic_email?(message)
        ::PmReplyOnly.brand_subject!(message)
        ::PmReplyOnly.banner_html!(message)
        ::PmReplyOnly.banner_text!(message)
      end
    rescue => e
      Rails.logger.warn("discourse-pm-reply-only: banner/subject skipped: #{e.class}: #{e.message}")
    end
  end
end
