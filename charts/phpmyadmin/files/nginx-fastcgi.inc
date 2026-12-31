fastcgi_pass 127.0.0.1:9000;
fastcgi_param SCRIPT_FILENAME   /var/www/html$fastcgi_script_name;
fastcgi_param SCRIPT_NAME       $fastcgi_script_name;
fastcgi_param QUERY_STRING      $query_string;
fastcgi_param REQUEST_METHOD    $request_method;
fastcgi_param CONTENT_TYPE      $content_type;
fastcgi_param CONTENT_LENGTH    $content_length;
fastcgi_param REQUEST_URI       $request_uri;
fastcgi_param DOCUMENT_URI      $document_uri;
fastcgi_param DOCUMENT_ROOT     /var/www/html;
fastcgi_param SERVER_PROTOCOL   $server_protocol;
fastcgi_param GATEWAY_INTERFACE CGI/1.1;
fastcgi_param SERVER_SOFTWARE   nginx;
fastcgi_param REMOTE_ADDR       $remote_addr;
fastcgi_param REMOTE_PORT       $remote_port;
fastcgi_param SERVER_ADDR       $server_addr;
fastcgi_param SERVER_PORT       $server_port;
fastcgi_param SERVER_NAME       $host;
fastcgi_param HTTPS             $app_https if_not_empty;
fastcgi_param REDIRECT_STATUS   200;
fastcgi_param SIGN_IN           $sign_in;
# phpMyAdmin gets the address nginx worked out, not what a visitor claims.
fastcgi_param HTTP_X_FORWARDED_FOR $remote_addr;
fastcgi_param HTTP_PROXY        "";
# These are set by nginx, once.
fastcgi_hide_header X-Powered-By;
fastcgi_hide_header X-Frame-Options;
fastcgi_hide_header X-Content-Type-Options;
fastcgi_hide_header Referrer-Policy;
# Long security headers; an export goes straight to the browser, not through a file.
fastcgi_buffer_size 32k;
fastcgi_buffers 16 32k;
fastcgi_max_temp_file_size 0;
fastcgi_read_timeout @TIMEOUT@s;
fastcgi_send_timeout @TIMEOUT@s;
