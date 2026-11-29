<?php
/**
 * Plugin Name: Tutor LMS - Briofold Gateway
 * Plugin URI: https://github.com/masharzy/ekmivo/tree/main/integrations/tutor-lms
 * Description: Briofold Gateway integration for Tutor LMS
 * Version: 1.0.0
 * Requires at least: 6.2
 * Requires PHP: 7.4
 * Author: Briofold
 * Author URI: https://briofold.tech
 * License: MIT
 * License URI: https://opensource.org/licenses/MIT
 * Text Domain: tutor-briofold
 * Domain Path: /languages
 *
 * @package Briofold\Tutor
 */

if ( ! defined( 'ABSPATH' ) ) {
	exit; // Exit if accessed directly.
}

/**
 * Plugin constants.
 */
define( 'TUTOR_BRIOFOLD_FILE', __FILE__ );
define( 'TUTOR_BRIOFOLD_DIR', dirname( TUTOR_BRIOFOLD_FILE ) );

/**
 * Autoloader.
 */
// Briofold: a small PSR-4 loader, so the plugin works without running composer.
spl_autoload_register(
	function ( $class ) {
		$prefix = 'Briofold\\Tutor\\';
		if ( 0 !== strpos( $class, $prefix ) ) {
			return;
		}
		$file = TUTOR_BRIOFOLD_DIR . '/src/' . str_replace( '\\', '/', substr( $class, strlen( $prefix ) ) ) . '.php';
		if ( is_readable( $file ) ) {
			require $file;
		}
	}
);

/**
 * Initialize plugin.
 */
if ( class_exists( \Briofold\Tutor\Core\Plugin::class ) ) {
	\Briofold\Tutor\Core\Plugin::run();
}
