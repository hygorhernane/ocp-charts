-- The configuration of the image, with the sign-in and the limit of the chart.
pidfile = "/tmp/prosody/prosody.pid"
data_path = "/var/lib/prosody"
certificates = "/tmp/prosody/certs"
log = { { levels = { min = "{{ .Values.xmpp.logLevel }}" }, to = "console" } }
plugin_paths = { "/usr/share/jitsi-meet/prosody-plugins/" }
modules_enabled = { "roster"; "saslauth"; "tls"; "disco"; "ping"; "http"; "limits"; }
modules_disabled = { "s2s"; "offline"; }
interfaces = { "*" }
c2s_ports = { 5222 }
http_ports = { 5280 }
http_interfaces = { "*" }
http_default_host = "meet.jitsi"
https_ports = { }
c2s_require_encryption = false
allow_unencrypted_plain_auth = true
consider_bosh_secure = true
consider_websocket_secure = true
cross_domain_bosh = false
storage = "internal"
component_admins_as_room_owners = true
muc_mapper_domain_base = "meet.jitsi"
unlimited_jids = { "focus@auth.meet.jitsi", "jvb@auth.meet.jitsi" }
smacks_max_unacked_stanzas = 5
smacks_hibernation_time = 60
smacks_max_old_sessions = 1

VirtualHost "meet.jitsi"
    authentication = "{{ ternary "internal_hashed" "jitsi-anonymous" .Values.jitsi.login.enabled }}"
    modules_enabled = { "bosh"; "websocket"; "smacks"; "ping"; "features_identity"; "conference_duration";
                        "muc_lobby_rooms"; "muc_breakout_rooms"; "filter_direct_messages"; }
    lobby_muc = "lobby.meet.jitsi"
    breakout_rooms_muc = "breakout.meet.jitsi"
    main_muc = "conference.meet.jitsi"
    admins = { "focus@auth.meet.jitsi" }
{{- if .Values.jitsi.login.enabled }}

-- Guests: they can join a meeting, but not start one (Jicofo refuses it).
VirtualHost "guest.meet.jitsi"
    authentication = "jitsi-anonymous"
    modules_enabled = { "bosh"; "websocket"; "smacks"; "ping"; "features_identity"; "conference_duration";
                        "muc_lobby_rooms"; "muc_breakout_rooms"; "filter_direct_messages"; }
    lobby_muc = "lobby.meet.jitsi"
    breakout_rooms_muc = "breakout.meet.jitsi"
    main_muc = "conference.meet.jitsi"
{{- end }}

Component "conference.meet.jitsi" "muc"
    restrict_room_creation = true
    storage = "memory"
    modules_enabled = { "muc_hide_all"; "muc_meeting_id"; "muc_domain_mapper"; "muc_rate_limit";
                        "muc_password_whitelist"; "muc_resource_validate";{{ if .Values.jitsi.maxParticipants }} "muc_max_occupants";{{ end }} }
{{- with .Values.jitsi.maxParticipants }}
    muc_max_occupants = {{ . }}   -- without Jicofo, which is on the list below
    muc_access_whitelist = { "focus@auth.meet.jitsi" }
{{- end }}
    admins = { "focus@auth.meet.jitsi" }
    muc_password_whitelist = { "focus@auth.meet.jitsi" }
    muc_room_locking = false
    muc_room_default_public_jids = true

Component "breakout.meet.jitsi" "muc"
    restrict_room_creation = true
    storage = "memory"
    modules_enabled = { "muc_hide_all"; "muc_meeting_id"; "muc_domain_mapper"; "muc_rate_limit"; "muc_resource_validate"; }
    admins = { "focus@auth.meet.jitsi" }
    muc_room_locking = false
    muc_room_default_public_jids = true

Component "internal.auth.meet.jitsi" "muc"
    storage = "memory"
    modules_enabled = { "muc_hide_all"; "muc_filter_access"; "ping"; }
    muc_filter_whitelist = { "auth.meet.jitsi" }
    admins = { "focus@auth.meet.jitsi", "jvb@auth.meet.jitsi" }
    muc_room_locking = false
    muc_room_default_public_jids = true

VirtualHost "auth.meet.jitsi"
    modules_enabled = { "limits_exception"; "smacks"; }
    authentication = "internal_hashed"
    smacks_hibernation_time = 15

Component "focus.meet.jitsi" "client_proxy"
    target_address = "focus@auth.meet.jitsi"
Component "speakerstats.meet.jitsi" "speakerstats_component"
    muc_component = "conference.meet.jitsi"
Component "endconference.meet.jitsi" "end_conference"
    muc_component = "conference.meet.jitsi"
Component "avmoderation.meet.jitsi" "av_moderation_component"
    muc_component = "conference.meet.jitsi"
Component "lobby.meet.jitsi" "muc"
    storage = "memory"
    restrict_room_creation = true
    muc_room_locking = false
    muc_room_default_public_jids = true
    modules_enabled = { "muc_hide_all"; "muc_rate_limit"; }
Component "metadata.meet.jitsi" "room_metadata_component"
    muc_component = "conference.meet.jitsi"
    breakout_rooms_component = "breakout.meet.jitsi"
Component "polls.meet.jitsi" "polls_component"
