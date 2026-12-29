<?php
// Database settings. GLPI's config_db.php on the data volume only points here, so no password is stored there.
class DB extends DBmysql {
    public $use_utf8mb4 = true;
    public $allow_datetime = false;
    public $allow_signed_keys = false;
    public function __construct($choice = null) {
        $this->dbhost = getenv('CHART_DB_HOST') . ':' . getenv('CHART_DB_PORT');
        $this->dbuser = getenv('CHART_DB_USER');
        $this->dbdefault = getenv('CHART_DB_NAME');
        $this->dbpassword = rawurlencode(rtrim(file_get_contents('/secrets/db-password'), "\r\n"));
        $this->use_timezones = getenv('CHART_DB_TIMEZONES') === '1';
        parent::__construct($choice);
    }
}
