<?php
// "console.php chart [first]": apply limesurvey.settings and limesurvey.smtp. LimeSurvey finds it through YII_CONSOLE_COMMANDS.
class ChartCommand extends CConsoleCommand
{
    #[\Override]
    public function run($args)
    {
        Yii::import('application.helpers.common_helper', true);
        $site = json_decode(file_get_contents('/config/site.json'), true);
        $new = $site['settings'];
        if (($args[0] ?? '') === 'first') {
            $new += ['defaultlang' => $site['language'], 'siteadminname' => $site['adminName'],
                'siteadminemail' => $site['adminEmail'], 'siteadminbounce' => $site['adminEmail']];
        }
        LSActiveRecord::encryptSingle('x');   // makes the encryption keys on the first run
        $password = is_readable('/secrets/smtp-password') ? rtrim(file_get_contents('/secrets/smtp-password'), "\r\n") : null;
        if ($password !== null) { $new['emailsmtppassword'] = LSActiveRecord::encryptSingle($password); }
        $set = [];
        foreach ($new as $name => $value) {
            $value = is_bool($value) ? (string) (int) $value : (string) $value;
            if ($this->stored($name) === $value) { continue; }
            $row = SettingGlobal::setSetting($name, $value);
            if ($row->hasErrors() || $this->stored($name) !== $value) {
                fwrite(STDERR, "LimeSurvey does not accept the setting $name (options of config.php belong in limesurvey.config): " . json_encode($row->getErrors()) . "\n");
                return 1;
            }
            $set[] = $name;
        }
        if ($set) { echo 'set ' . implode(', ', $set) . "\n"; }
        return 0;
    }

    private function stored(string $name): ?string
    {
        $v = Yii::app()->db->createCommand()->select('stg_value')->from('{{settings_global}}')->where('stg_name = :n', [':n' => $name])->queryScalar();
        return $v === false ? null : (string) $v;
    }
}
